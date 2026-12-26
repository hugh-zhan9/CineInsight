package services

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
	"video-master/database"
	"video-master/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
	"video-master/services/subtitleparser"
)

const (
	videoQAMaxSessions        = 16
	videoQAMaxTurnsPerSession = 20
	videoQASessionTTL         = 30 * time.Minute
	videoQAMaxTrackedRequests = 128
	videoQARequestTTL         = 10 * time.Minute
	videoQAMaxQuestionRunes   = 500
)

type PrepareVideoQARequest struct {
	VideoID uint `json:"video_id"`
}

type VideoQAPreparation struct {
	VideoID               uint   `json:"video_id"`
	Title                 string `json:"title"`
	DurationMS            int64  `json:"duration_ms"`
	SourceVersion         string `json:"source_version"`
	CanAsk                bool   `json:"can_ask"`
	UnavailableReason     string `json:"unavailable_reason,omitempty"`
	ContextMode           string `json:"context_mode"`
	HasSavedAnalysis      bool   `json:"has_saved_analysis"`
	AnalysisStale         bool   `json:"analysis_stale"`
	AnalysisID            *uint  `json:"analysis_id,omitempty"`
	AnalysisFingerprint   string `json:"analysis_fingerprint,omitempty"`
	SubtitleFingerprint   string `json:"subtitle_fingerprint,omitempty"`
	EventCount            int    `json:"event_count"`
	SubtitleSegmentCount  int    `json:"subtitle_segment_count"`
	EstimatedContextChars int    `json:"estimated_context_chars"`
	Provider              string `json:"provider"`
	Model                 string `json:"model"`
	ProviderRevision      string `json:"provider_revision"`
	VisionZoomAvailable   bool   `json:"vision_zoom_available"`
	VisionProvider        string `json:"vision_provider,omitempty"`
	VisionModel           string `json:"vision_model,omitempty"`
	VisionRevision        string `json:"vision_revision,omitempty"`
}

type VideoQAVisualZoomConfirmation struct {
	VisionRevision  string           `json:"vision_revision"`
	Ranges          []TimeIntervalMS `json:"ranges"`
	MaxFrames       int              `json:"max_frames"`
	ConfirmedImages bool             `json:"confirmed_images"`
}

type VideoQAZoomSuggestion struct {
	StartMS int64  `json:"start_ms"`
	EndMS   int64  `json:"end_ms"`
	Reason  string `json:"reason,omitempty"`
}

type AskVideoRequest struct {
	RequestID           string                         `json:"request_id"`
	SessionID           string                         `json:"session_id,omitempty"`
	VideoID             uint                           `json:"video_id"`
	SourceVersion       string                         `json:"source_version"`
	AnalysisFingerprint string                         `json:"analysis_fingerprint,omitempty"`
	SubtitleFingerprint string                         `json:"subtitle_fingerprint,omitempty"`
	ProviderRevision    string                         `json:"provider_revision"`
	Question            string                         `json:"question"`
	ConfirmedDisclosure bool                           `json:"confirmed_disclosure"`
	VisualZoom          *VideoQAVisualZoomConfirmation `json:"visual_zoom,omitempty"`
}

type VideoQACitation struct {
	RefType  string `json:"ref_type"`
	RefID    int    `json:"ref_id"`
	StartMS  int64  `json:"start_ms"`
	EndMS    int64  `json:"end_ms"`
	Label    string `json:"label"`
	Clamped  bool   `json:"clamped,omitempty"`
	FrameURL string `json:"frame_url"`
}

type VideoQAAnswer struct {
	RequestID           string                  `json:"request_id"`
	SessionID           string                  `json:"session_id"`
	TurnID              string                  `json:"turn_id"`
	VideoID             uint                    `json:"video_id"`
	SourceVersion       string                  `json:"source_version"`
	Answer              string                  `json:"answer"`
	Grounded            bool                    `json:"grounded"`
	Citations           []VideoQACitation       `json:"citations"`
	DroppedCitations    int                     `json:"dropped_citations,omitempty"`
	NeedsVisualZoom     bool                    `json:"needs_visual_zoom"`
	SuggestedZoomRanges []VideoQAZoomSuggestion `json:"suggested_zoom_ranges,omitempty"`
	EstimatedZoomFrames int                     `json:"estimated_zoom_frames,omitempty"`
	UsedVisualZoom      bool                    `json:"used_visual_zoom"`
	VisualFramesSent    int                     `json:"visual_frames_sent,omitempty"`
	Model               string                  `json:"model"`
	Notices             []string                `json:"notices,omitempty"`
	CreatedAt           time.Time               `json:"created_at" ts_type:"string"`
}

type VideoQACancelState struct {
	RequestID string `json:"request_id"`
	Status    string `json:"status"`
}

type SaveVideoQABookmarkRequest struct {
	SessionID     string   `json:"session_id"`
	TurnID        string   `json:"turn_id"`
	CitationIndex int      `json:"citation_index"`
	Title         string   `json:"title,omitempty"`
	Note          string   `json:"note,omitempty"`
	Tags          []string `json:"tags,omitempty"`
}

type VideoQAPreparationResult struct {
	Status string              `json:"status"`
	Data   *VideoQAPreparation `json:"data"`
	Error  *ExperienceError    `json:"error"`
}

type VideoQAAnswerResult struct {
	Status string           `json:"status"`
	Data   *VideoQAAnswer   `json:"data"`
	Error  *ExperienceError `json:"error"`
}

type VideoQACancelResult struct {
	Status string              `json:"status"`
	Data   *VideoQACancelState `json:"data"`
	Error  *ExperienceError    `json:"error"`
}

type VideoQABookmarkResult struct {
	Status string           `json:"status"`
	Data   *BookmarkDTO     `json:"data"`
	Error  *ExperienceError `json:"error"`
}

type videoQARequestState struct {
	db      *gorm.DB
	cancel  context.CancelFunc
	status  string
	isZoom  bool
	expires time.Time
}

type videoQASession struct {
	id                  string
	db                  *gorm.DB
	videoID             uint
	sourceVersion       string
	analysisFingerprint string
	turns               []videoQATurnRecord
	lastAccess          time.Time
}

// VideoQAService owns ephemeral Ask-This-Video sessions and request cancellation.
// Default Q&A operates purely on persisted timeline events + summary + subtitles (0 image resend).
type VideoQAService struct {
	mu        sync.Mutex
	closed    bool
	workers   sync.WaitGroup
	textAI    *TextAIService
	analysis  ContentAnalysisReader
	zoom      VideoVisualZoomProvider
	bookmarks *BookmarkService
	now       func() time.Time
	sessions  map[string]*videoQASession
	requests  map[string]*videoQARequestState
}

func NewVideoQAService(textAI *TextAIService, analysis ContentAnalysisReader, zoom VideoVisualZoomProvider, bookmarks *BookmarkService) *VideoQAService {
	return &VideoQAService{
		textAI:    textAI,
		analysis:  analysis,
		zoom:      zoom,
		bookmarks: bookmarks,
		now:       time.Now,
		sessions:  map[string]*videoQASession{},
		requests:  map[string]*videoQARequestState{},
	}
}

func (s *VideoQAService) SetContentAnalysisReader(reader ContentAnalysisReader) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.analysis = reader
}

func (s *VideoQAService) SetVisualZoomProvider(zoom VideoVisualZoomProvider) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.zoom = zoom
}

func (s *VideoQAService) SetBookmarkService(bookmarks *BookmarkService) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.bookmarks = bookmarks
}

func (s *VideoQAService) deps() (*TextAIService, ContentAnalysisReader, VideoVisualZoomProvider, *BookmarkService) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.textAI, s.analysis, s.zoom, s.bookmarks
}

func (s *VideoQAService) pruneLocked() {
	now := s.now()
	for id, req := range s.requests {
		if req.db != database.DB || !now.Before(req.expires) {
			if req.cancel != nil {
				req.cancel()
			}
			delete(s.requests, id)
		}
	}
	for id, sess := range s.sessions {
		if sess.db != database.DB || now.Sub(sess.lastAccess) > videoQASessionTTL {
			delete(s.sessions, id)
		}
	}
}

func (s *VideoQAService) InvalidateSessions() {
	if s == nil {
		return
	}
	s.mu.Lock()
	for _, req := range s.requests {
		if req.status == "running" {
			req.status = "cancelled"
			if req.cancel != nil {
				req.cancel()
			}
		}
	}
	s.sessions = map[string]*videoQASession{}
	s.mu.Unlock()
}

func (s *VideoQAService) CancelActiveZoomRequests() int {
	if s == nil {
		return 0
	}
	s.mu.Lock()
	cancelled := 0
	for _, req := range s.requests {
		if req.status == "running" && req.isZoom {
			req.status = "cancelled"
			if req.cancel != nil {
				req.cancel()
			}
			cancelled++
		}
	}
	s.mu.Unlock()
	return cancelled
}

func (s *VideoQAService) StopAndWait() {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.closed = true
	for _, req := range s.requests {
		if req.status == "running" {
			req.status = "cancelled"
		}
		if req.cancel != nil {
			req.cancel()
		}
	}
	s.requests = map[string]*videoQARequestState{}
	s.sessions = map[string]*videoQASession{}
	s.mu.Unlock()
	s.workers.Wait()
}

func (s *VideoQAService) Reopen() {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.closed = false
	s.mu.Unlock()
}

type videoQAInputData struct {
	video               models.Video
	sourceVersion       string
	durationMS          int64
	analysis            *VideoContentAnalysisView
	hasSavedAnalysis    bool
	analysisStale       bool
	analysisFingerprint string
	cues                []chapterCue
	subtitleFingerprint string
	contextMode         string
}

func loadSubtitleCuesForQA(db *gorm.DB, videoID uint, durationMS int64) ([]chapterCue, string, error) {
	silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
	var rows []models.SubtitleSegment
	if err := silent.Where("video_id = ?", videoID).Order("segment_index ASC, id ASC").Limit(20001).Find(&rows).Error; err != nil {
		return nil, "", err
	}
	if len(rows) == 0 {
		return nil, "", nil
	}
	cues := make([]chapterCue, 0, len(rows))
	hash := sha256.New()
	for i, row := range rows {
		if i >= 20000 {
			break
		}
		startMS := row.StartTimeMs
		endMS := row.EndTimeMs
		if startMS < 0 {
			startMS = 0
		}
		if durationMS > 0 && endMS > durationMS {
			endMS = durationMS
		}
		if endMS <= startMS {
			continue
		}
		text := strings.TrimSpace(row.Text)
		if text == "" {
			continue
		}
		cues = append(cues, chapterCue{ID: i + 1, StartMS: startMS, EndMS: endMS, Text: text})
		_, _ = fmt.Fprintf(hash, "%d:%d:%d:%s\n", row.SegmentIndex, startMS, endMS, text)
	}
	if len(cues) == 0 {
		return nil, "", nil
	}
	return cues, hex.EncodeToString(hash.Sum(nil)), nil
}

func loadSidecarSRTCuesForQA(ctx context.Context, videoPath string, durationMS int64) ([]chapterCue, string, error) {
	srtPath := subtitleparser.SRTPathForVideo(videoPath)
	release, err := lockSubtitleFileContext(ctx, srtPath)
	if err != nil {
		return nil, "", err
	}
	defer release()
	content, fingerprint, _, err := readSubtitleForEditing(srtPath)
	if err != nil {
		return nil, "", err
	}
	if err := ensureUTF8SubtitleContent(content); err != nil {
		return nil, "", err
	}
	entries, err := subtitleparser.ParseStrict(content)
	if err != nil || len(entries) == 0 {
		return nil, "", err
	}
	cues := make([]chapterCue, 0, len(entries))
	for i, entry := range entries {
		if i >= 20000 {
			break
		}
		startMS := entry.StartTimeMs
		endMS := entry.EndTimeMs
		if startMS < 0 {
			startMS = 0
		}
		if durationMS > 0 && endMS > durationMS {
			endMS = durationMS
		}
		if endMS <= startMS {
			continue
		}
		text := strings.TrimSpace(entry.Text)
		if text == "" {
			continue
		}
		cues = append(cues, chapterCue{ID: i + 1, StartMS: startMS, EndMS: endMS, Text: text})
	}
	if len(cues) == 0 {
		return nil, "", nil
	}
	return cues, chapterSubtitleFingerprint(fingerprint), nil
}

func (s *VideoQAService) loadVideoQAInput(ctx context.Context, videoID uint) (*videoQAInputData, error) {
	if videoID == 0 || videoID > experienceMaxSafeInteger {
		return nil, ErrVideoQAInvalid
	}
	_, analysisReader, _, _ := s.deps()

	// Read published analysis OUTSIDE rLockLibraryPathsContext to avoid nested RLock.
	var rawAnalysis *VideoContentAnalysisView
	if analysisReader != nil {
		view, err := analysisReader.GetAnalysis(ctx, videoID)
		if err != nil && !errors.Is(err, ErrContentAnalysisNotFound) {
			return nil, err
		}
		rawAnalysis = view
	}

	unlock, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, err
	}
	defer unlock()

	data := &videoQAInputData{contextMode: "none"}
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		video, info, err := bookmarkSourceInScope(silent, videoID)
		if err != nil {
			return err
		}
		if err := silent.Preload("Tags").First(&video, videoID).Error; err != nil {
			return err
		}
		data.video = video
		data.sourceVersion = videoSourceVersion(videoID, info.Size(), info.ModTime().UnixNano())
		data.durationMS = chapterDuration(video)

		if rawAnalysis != nil {
			data.hasSavedAnalysis = true
			usable := (rawAnalysis.Freshness == AnalysisFreshnessFresh || rawAnalysis.Freshness == AnalysisFreshnessStaleSubtitle) &&
				rawAnalysis.SourceVersion == data.sourceVersion &&
				rawAnalysis.AnalysisFingerprint != ""
			if usable {
				var persisted models.VideoContentAnalysis
				if dbErr := silent.Select("id", "source_version", "analysis_fingerprint").Where("video_id = ?", videoID).First(&persisted).Error; dbErr == nil {
					if persisted.ID != rawAnalysis.ID || persisted.SourceVersion != data.sourceVersion || persisted.AnalysisFingerprint != rawAnalysis.AnalysisFingerprint {
						usable = false
					}
				} else if !errors.Is(dbErr, gorm.ErrRecordNotFound) {
					return dbErr
				}
			}
			if usable {
				data.analysis = rawAnalysis
				data.analysisFingerprint = rawAnalysis.AnalysisFingerprint
			} else {
				data.analysisStale = true
			}
		}

		cues, subFP, err := loadSubtitleCuesForQA(silent, videoID, data.durationMS)
		if err != nil {
			return err
		}
		if len(cues) == 0 && strings.TrimSpace(video.Path) != "" {
			if srtCues, srtFP, srtErr := loadSidecarSRTCuesForQA(ctx, video.Path, data.durationMS); srtErr == nil && len(srtCues) > 0 {
				cues = srtCues
				subFP = srtFP
			}
		}
		data.cues = cues
		data.subtitleFingerprint = subFP
		return nil
	})
	if err != nil {
		return nil, err
	}

	hasAnalysis := data.analysis != nil
	hasSubtitles := len(data.cues) > 0
	switch {
	case hasAnalysis && hasSubtitles:
		data.contextMode = "analysis_and_subtitle"
	case hasAnalysis:
		data.contextMode = "analysis_only"
	case hasSubtitles:
		data.contextMode = "subtitle_only"
	default:
		data.contextMode = "none"
	}
	return data, nil
}

func (s *VideoQAService) PrepareVideoQA(ctx context.Context, req PrepareVideoQARequest) (*VideoQAPreparation, error) {
	if req.VideoID == 0 || req.VideoID > experienceMaxSafeInteger {
		return nil, ErrVideoQAInvalid
	}
	textAI, _, zoomProvider, _ := s.deps()
	if textAI == nil {
		return nil, ErrVideoQAUnavailable
	}

	input, err := s.loadVideoQAInput(ctx, req.VideoID)
	if err != nil {
		if errors.Is(err, ErrBookmarkSourceUnavailable) {
			return &VideoQAPreparation{
				VideoID:           req.VideoID,
				CanAsk:            false,
				UnavailableReason: "source_unavailable",
				ContextMode:       "none",
			}, nil
		}
		return nil, err
	}

	routing, err := textAI.RoutingStatus(ctx)
	if err != nil {
		return nil, err
	}
	qaPurpose := routing.Purposes[AIPurposeVideoQA]
	zoomPurpose := routing.Purposes[AIPurposeVideoQAZoom]

	prep := &VideoQAPreparation{
		VideoID:              req.VideoID,
		Title:                qaVisibleTitle(input.video),
		DurationMS:           input.durationMS,
		SourceVersion:        input.sourceVersion,
		ContextMode:          input.contextMode,
		HasSavedAnalysis:     input.hasSavedAnalysis,
		AnalysisStale:        input.analysisStale,
		AnalysisFingerprint:  input.analysisFingerprint,
		SubtitleFingerprint:  input.subtitleFingerprint,
		SubtitleSegmentCount: len(input.cues),
		Provider:             routing.Text.Provider,
		Model:                routing.Text.Model,
		ProviderRevision:     qaPurpose.Revision,
	}
	if input.analysis != nil {
		id := input.analysis.ID
		prep.AnalysisID = &id
		prep.EventCount = len(input.analysis.Events)
	}

	if zoomProvider != nil && zoomPurpose.Enabled {
		if vs, vsErr := zoomProvider.VisionStatus(ctx); vsErr == nil && vs != nil && vs.Available {
			prep.VisionZoomAvailable = true
			prep.VisionProvider = vs.Provider
			prep.VisionModel = vs.Model
			prep.VisionRevision = vs.Revision
			if prep.VisionRevision == "" {
				prep.VisionRevision = zoomPurpose.Revision
			}
		}
	}

	built := buildVideoQAContext(input.video, input.durationMS, input.analysis, input.cues, nil, nil, "", "")
	prep.EstimatedContextChars = built.Runes

	switch {
	case !qaPurpose.Enabled:
		prep.CanAsk = false
		prep.UnavailableReason = "qa_disabled"
	case !routing.Text.Available:
		prep.CanAsk = false
		prep.UnavailableReason = "provider_unavailable"
	case input.contextMode == "none":
		prep.CanAsk = false
		prep.UnavailableReason = "analysis_and_subtitle_missing"
	default:
		prep.CanAsk = true
	}
	return prep, nil
}

func validateQAQuestion(raw string) (string, error) {
	q := strings.TrimSpace(raw)
	if q == "" || !utf8.ValidString(q) || utf8.RuneCountInString(q) > videoQAMaxQuestionRunes {
		return "", ErrVideoQAInvalid
	}
	for _, r := range q {
		if unicode.IsControl(r) && r != '\n' && r != '\t' {
			return "", ErrVideoQAInvalid
		}
	}
	return q, nil
}

func validateVideoQAZoomConfirmation(zoom *VideoQAVisualZoomConfirmation, durationMS int64) error {
	if zoom == nil {
		return nil
	}
	if !zoom.ConfirmedImages || zoom.VisionRevision == "" ||
		len(zoom.Ranges) < 1 || len(zoom.Ranges) > videoQAMaxZoomRanges ||
		zoom.MaxFrames < 1 || zoom.MaxFrames > videoQAMaxZoomFrames ||
		durationMS <= 0 {
		return ErrVideoQAZoomInvalid
	}
	for _, r := range zoom.Ranges {
		if r.StartMS < 0 || r.EndMS <= r.StartMS || r.EndMS > durationMS || r.EndMS-r.StartMS > videoQAMaxZoomRangeMS {
			return ErrVideoQAZoomInvalid
		}
	}
	return nil
}

func (s *VideoQAService) beginRequest(owner context.Context, requestID string, isZoom bool) (context.Context, *videoQARequestState, func(), error) {
	if !validLibraryQueryRequestID(requestID) {
		return nil, nil, nil, ErrVideoQAInvalid
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return nil, nil, nil, ErrPlaybackQuiesced
	}
	s.pruneLocked()
	if prev := s.requests[requestID]; prev != nil {
		if prev.status == "cancelled" {
			return nil, nil, nil, context.Canceled
		}
		return nil, nil, nil, ErrVideoQARequestUsed
	}
	if len(s.requests) >= videoQAMaxTrackedRequests {
		return nil, nil, nil, errors.New("invalid_input: 问答请求过多，请稍后重试")
	}
	timeout := 60 * time.Second
	if isZoom {
		timeout = 90 * time.Second
	}
	ctx, cancel := context.WithTimeout(owner, timeout)
	state := &videoQARequestState{
		db:      database.DB,
		cancel:  cancel,
		status:  "running",
		isZoom:  isZoom,
		expires: s.now().Add(videoQARequestTTL),
	}
	s.requests[requestID] = state
	s.workers.Add(1)
	finish := func() {
		s.mu.Lock()
		if state.status == "running" {
			if ctx.Err() != nil {
				state.status = "cancelled"
			} else {
				state.status = "failed"
			}
		}
		s.mu.Unlock()
		cancel()
		s.workers.Done()
	}
	return ctx, state, finish, nil
}

func (s *VideoQAService) CancelVideoQA(ctx context.Context, requestID string) (*VideoQACancelState, error) {
	if !validLibraryQueryRequestID(requestID) {
		return nil, ErrVideoQAInvalid
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.pruneLocked()
	state := s.requests[requestID]
	if state == nil {
		if len(s.requests) >= videoQAMaxTrackedRequests {
			return nil, errors.New("invalid_input: 问答请求过多，请稍后重试")
		}
		state = &videoQARequestState{
			db:      database.DB,
			status:  "cancelled",
			expires: s.now().Add(videoQARequestTTL),
		}
		s.requests[requestID] = state
	}
	if state.status == "running" {
		state.status = "cancelled"
		if state.cancel != nil {
			state.cancel()
		}
	}
	return &VideoQACancelState{RequestID: requestID, Status: state.status}, nil
}

func zeroZoomFrames(frames []ZoomFrame) {
	for i := range frames {
		for j := range frames[i].JPEG {
			frames[i].JPEG[j] = 0
		}
		frames[i].JPEG = nil
	}
}

func (s *VideoQAService) AskVideo(owner context.Context, req AskVideoRequest) (*VideoQAAnswer, error) {
	if !req.ConfirmedDisclosure || req.VideoID == 0 || req.VideoID > experienceMaxSafeInteger || strings.TrimSpace(req.SourceVersion) == "" {
		return nil, ErrVideoQAInvalid
	}
	if req.SessionID != "" && !validLibraryQueryRequestID(req.SessionID) {
		return nil, ErrVideoQAInvalid
	}
	question, err := validateQAQuestion(req.Question)
	if err != nil {
		return nil, err
	}
	textAI, _, zoomProvider, _ := s.deps()
	if textAI == nil {
		return nil, ErrVideoQAUnavailable
	}

	isZoom := req.VisualZoom != nil
	reqCtx, opState, finish, err := s.beginRequest(owner, req.RequestID, isZoom)
	if err != nil {
		return nil, err
	}
	defer finish()

	if err := textAI.Validate(reqCtx, AIPurposeVideoQA, req.ProviderRevision); err != nil {
		if errors.Is(err, ErrTextAIDisabled) {
			return nil, ErrVideoQADisabled
		}
		return nil, err
	}

	input, err := s.loadVideoQAInput(reqCtx, req.VideoID)
	if err != nil {
		return nil, err
	}
	if input.sourceVersion != req.SourceVersion {
		return nil, ErrBookmarkSourceChanged
	}
	if input.contextMode == "none" {
		return nil, ErrVideoQAUnavailable
	}
	if req.AnalysisFingerprint != "" && input.analysisFingerprint != req.AnalysisFingerprint {
		return nil, ErrVideoQASessionExpired
	}
	if req.SubtitleFingerprint != "" && input.subtitleFingerprint != req.SubtitleFingerprint {
		return nil, ErrVideoQASessionExpired
	}

	if isZoom {
		if zoomProvider == nil {
			return nil, ErrVideoQAZoomInvalid
		}
		if err := validateVideoQAZoomConfirmation(req.VisualZoom, input.durationMS); err != nil {
			return nil, err
		}
		if err := zoomProvider.ValidateVisionGrant(reqCtx, AIPurposeVideoQAZoom, req.VisualZoom.VisionRevision); err != nil {
			return nil, ErrVideoQAZoomInvalid
		}
	}

	// Read existing session history if continuing a session.
	var history []videoQATurnRecord
	dbIdentity := database.DB
	if req.SessionID != "" {
		s.mu.Lock()
		s.pruneLocked()
		sess := s.sessions[req.SessionID]
		if sess == nil || sess.db != dbIdentity || sess.videoID != req.VideoID || sess.sourceVersion != req.SourceVersion {
			s.mu.Unlock()
			return nil, ErrVideoQASessionExpired
		}
		if sess.analysisFingerprint != "" && input.analysisFingerprint != sess.analysisFingerprint {
			s.mu.Unlock()
			return nil, ErrVideoQASessionExpired
		}
		history = append([]videoQATurnRecord(nil), sess.turns...)
		s.mu.Unlock()
	}

	// Fetch APIKey solely for redaction (never logged).
	redactionKey := ""
	modelUsed := ""
	if resolved, rErr := textAI.ResolveCapability(reqCtx, AICapabilityText); rErr == nil {
		redactionKey = resolved.APIKey
		modelUsed = resolved.Model
	}

	var zoomFrames []ZoomFrame
	if isZoom {
		if vs, vsErr := zoomProvider.VisionStatus(reqCtx); vsErr == nil && vs != nil && vs.Model != "" {
			modelUsed = vs.Model
		}
		zoomFrames, err = zoomProvider.ExtractZoomFrames(reqCtx, VisualZoomExtractRequest{
			VideoID:       req.VideoID,
			SourceVersion: input.sourceVersion,
			Intervals:     req.VisualZoom.Ranges,
			MaxFrames:     req.VisualZoom.MaxFrames,
			MaxWidth:      768,
		})
		if err != nil {
			return nil, err
		}
		defer zeroZoomFrames(zoomFrames)
		if len(zoomFrames) == 0 {
			return nil, ErrVideoQAZoomInvalid
		}
	}

	built := buildVideoQAContext(input.video, input.durationMS, input.analysis, input.cues, history, zoomFrames, question, redactionKey)
	if isZoom {
		if resolvedVision, rvErr := textAI.ResolveCapability(reqCtx, AICapabilityVision); rvErr == nil && resolvedVision.APIKey != "" && resolvedVision.APIKey != redactionKey {
			built.JSONText = strings.ReplaceAll(built.JSONText, resolvedVision.APIKey, "[redacted-secret]")
		}
	}
	startedAt := s.now()

	var rawReply string
	if isZoom {
		rawReply, err = zoomProvider.CompleteZoomVision(reqCtx, VisualZoomVisionRequest{
			Purpose:     AIPurposeVideoQAZoom,
			Revision:    req.VisualZoom.VisionRevision,
			Instruction: videoQAZoomInstruction,
			TextPayload: built.JSONText,
			Frames:      zoomFrames,
			TimeoutSec:  60,
		})
	} else {
		rawReply, err = textAI.CompleteText(reqCtx, AIPurposeVideoQA, req.ProviderRevision, videoQAInstruction, built.JSONText, TextCompletionOpts{})
	}
	built.JSONText = "" // Release input context promptly.
	if err != nil {
		log.Printf("[VideoQA] call failed video_id=%d context_mode=%s used_zoom=%v latency_ms=%d",
			req.VideoID, input.contextMode, isZoom, s.now().Sub(startedAt).Milliseconds())
		return nil, err
	}

	verified, err := verifyVideoQAResponse(rawReply, req.VideoID, input.sourceVersion, input.durationMS, built.SentEvents, built.SentCues, zoomFrames, isZoom)
	if err != nil {
		return nil, err
	}

	// Re-check grant & cancellation before publishing into memory session.
	if err := reqCtx.Err(); err != nil {
		return nil, err
	}
	if err := textAI.Validate(reqCtx, AIPurposeVideoQA, req.ProviderRevision); err != nil {
		return nil, err
	}
	if isZoom {
		if err := zoomProvider.ValidateVisionGrant(reqCtx, AIPurposeVideoQAZoom, req.VisualZoom.VisionRevision); err != nil {
			return nil, err
		}
	}

	now := s.now()
	sessionID := req.SessionID
	if sessionID == "" {
		sessionID = uuid.NewString()
	}
	turnID := uuid.NewString()

	s.mu.Lock()
	if s.closed || opState.status != "running" || database.DB != dbIdentity || reqCtx.Err() != nil {
		s.mu.Unlock()
		return nil, context.Canceled
	}
	s.pruneLocked()
	sess := s.sessions[sessionID]
	if sess == nil {
		if req.SessionID != "" {
			s.mu.Unlock()
			return nil, ErrVideoQASessionExpired
		}
		if len(s.sessions) >= videoQAMaxSessions {
			var oldestID string
			var oldestTime time.Time
			for id, candidate := range s.sessions {
				if oldestID == "" || candidate.lastAccess.Before(oldestTime) {
					oldestID, oldestTime = id, candidate.lastAccess
				}
			}
			delete(s.sessions, oldestID)
		}
		sess = &videoQASession{
			id:                  sessionID,
			db:                  dbIdentity,
			videoID:             req.VideoID,
			sourceVersion:       input.sourceVersion,
			analysisFingerprint: input.analysisFingerprint,
		}
		s.sessions[sessionID] = sess
	}
	sess.turns = append(sess.turns, videoQATurnRecord{
		TurnID:    turnID,
		Question:  question,
		Answer:    verified.Answer,
		Citations: append([]VideoQACitation(nil), verified.Citations...),
	})
	if len(sess.turns) > videoQAMaxTurnsPerSession {
		sess.turns = sess.turns[len(sess.turns)-videoQAMaxTurnsPerSession:]
	}
	sess.lastAccess = now
	opState.status = "completed"
	s.mu.Unlock()

	log.Printf("[VideoQA] completed video_id=%d context_mode=%s context_runes=%d events=%d cues=%d used_zoom=%v frames=%d citations=%d dropped=%d latency_ms=%d",
		req.VideoID, input.contextMode, built.Runes, len(built.SentEvents), len(built.SentCues), isZoom, len(zoomFrames), len(verified.Citations), verified.DroppedCitations, now.Sub(startedAt).Milliseconds())

	return &VideoQAAnswer{
		RequestID:           req.RequestID,
		SessionID:           sessionID,
		TurnID:              turnID,
		VideoID:             req.VideoID,
		SourceVersion:       input.sourceVersion,
		Answer:              verified.Answer,
		Grounded:            verified.Grounded,
		Citations:           verified.Citations,
		DroppedCitations:    verified.DroppedCitations,
		NeedsVisualZoom:     verified.NeedsVisualZoom,
		SuggestedZoomRanges: verified.SuggestedZoomRanges,
		EstimatedZoomFrames: verified.EstimatedZoomFrames,
		UsedVisualZoom:      isZoom,
		VisualFramesSent:    len(zoomFrames),
		Model:               modelUsed,
		Notices:             verified.Notices,
		CreatedAt:           now,
	}, nil
}

func (s *VideoQAService) SaveVideoQAToBookmark(ctx context.Context, req SaveVideoQABookmarkRequest) (*BookmarkDTO, error) {
	if !validLibraryQueryRequestID(req.SessionID) || !validLibraryQueryRequestID(req.TurnID) {
		return nil, ErrVideoQAInvalid
	}
	_, _, _, bookmarks := s.deps()
	if bookmarks == nil {
		return nil, ErrVideoQAUnavailable
	}

	s.mu.Lock()
	s.pruneLocked()
	sess := s.sessions[req.SessionID]
	if sess == nil || sess.db != database.DB {
		s.mu.Unlock()
		return nil, ErrVideoQASessionExpired
	}
	var found *videoQATurnRecord
	for i := range sess.turns {
		if sess.turns[i].TurnID == req.TurnID {
			copyTurn := sess.turns[i]
			found = &copyTurn
			break
		}
	}
	videoID := sess.videoID
	sourceVersion := sess.sourceVersion
	sess.lastAccess = s.now()
	s.mu.Unlock()

	if found == nil {
		return nil, ErrVideoQASessionExpired
	}
	idx := req.CitationIndex
	if idx == -1 {
		idx = 0
	}
	if idx < 0 || idx >= len(found.Citations) {
		return nil, ErrVideoQAInvalid
	}
	cit := found.Citations[idx]
	endMS := cit.EndMS

	title := strings.TrimSpace(req.Title)
	if title == "" {
		title = cleanQAText(found.Question, 100, false)
	}
	if title == "" {
		title = cit.Label
	}
	note := strings.TrimSpace(req.Note)
	if note == "" {
		note = fmt.Sprintf("问：%s\n答：%s", cleanQAText(found.Question, 300, true), cleanQAText(found.Answer, 1200, true))
	}
	tags := req.Tags
	if len(tags) == 0 {
		tags = []string{"AI问答"}
	}
	return bookmarks.Save(ctx, BookmarkInput{
		VideoID:     videoID,
		StartMS:     cit.StartMS,
		EndMS:       &endMS,
		Title:       title,
		Note:        note,
		Tags:        tags,
		SourceToken: sourceVersion,
	})
}
