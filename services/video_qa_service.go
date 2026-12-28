package services

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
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
	videoQAMaxSessions            = 16
	videoQAMaxTurnsPerSession     = 20
	videoQASessionTTL             = 30 * time.Minute
	videoQAMaxTrackedRequests     = 128
	videoQARequestTTL             = 10 * time.Minute
	videoQAMaxQuestionRunes       = 500
	videoQAAgentMaxToolRounds     = 4
	videoQAAgentMaxCallsPerRound  = 4
	videoQAAgentMaxTotalFrames    = 6
	videoQAAgentMaxFramesPerCall  = 4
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
	RequestID                string                         `json:"request_id"`
	SessionID                string                         `json:"session_id,omitempty"`
	VideoID                  uint                           `json:"video_id"`
	SourceVersion            string                         `json:"source_version"`
	AnalysisFingerprint      string                         `json:"analysis_fingerprint,omitempty"`
	SubtitleFingerprint      string                         `json:"subtitle_fingerprint,omitempty"`
	ProviderRevision         string                         `json:"provider_revision"`
	Question                 string                         `json:"question"`
	ConfirmedDisclosure      bool                           `json:"confirmed_disclosure"`
	AutoToolLoop             bool                           `json:"auto_tool_loop,omitempty"`
	DisableAutoVisualInspect bool                           `json:"disable_auto_visual_inspect,omitempty"`
	VisualZoom               *VideoQAVisualZoomConfirmation `json:"visual_zoom,omitempty"`
}

type VideoQAToolStep struct {
	Tool       string `json:"tool"`
	Summary    string `json:"summary"`
	Count      int    `json:"count,omitempty"`
	DurationMS int64  `json:"duration_ms"`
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
	ToolSteps           []VideoQAToolStep       `json:"tool_steps,omitempty"`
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
	people              []string
	chapters            []videoQAChapterBrief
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

		var peopleRows []models.Person
		if pErr := silent.Joins("JOIN video_people ON video_people.person_id = people.id").
			Where("video_people.video_id = ?", videoID).
			Order("people.display_name ASC, people.id ASC").
			Limit(50).
			Find(&peopleRows).Error; pErr == nil && len(peopleRows) > 0 {
			names := make([]string, 0, len(peopleRows))
			for _, p := range peopleRows {
				if name := strings.TrimSpace(p.DisplayName); name != "" {
					names = append(names, name)
				}
			}
			data.people = names
		}

		var chapterSet models.ChapterSet
		if chErr := silent.Where("video_id = ?", videoID).First(&chapterSet).Error; chErr == nil {
			var chRows []models.VideoChapter
			if rowErr := silent.Where("set_id = ?", chapterSet.ID).Order("position ASC, start_ms ASC").Limit(200).Find(&chRows).Error; rowErr == nil && len(chRows) > 0 {
				chapters := make([]videoQAChapterBrief, 0, len(chRows))
				for _, ch := range chRows {
					chapters = append(chapters, videoQAChapterBrief{
						Title:   strings.TrimSpace(ch.Title),
						Summary: strings.TrimSpace(ch.Summary),
						StartMS: ch.StartMS,
						EndMS:   ch.EndMS,
					})
				}
				data.chapters = chapters
			}
		}
		if len(data.chapters) == 0 && data.analysis != nil && len(data.analysis.ChapterSeeds) > 0 {
			chapters := make([]videoQAChapterBrief, 0, len(data.analysis.ChapterSeeds))
			for _, seed := range data.analysis.ChapterSeeds {
				chapters = append(chapters, videoQAChapterBrief{
					Title:   strings.TrimSpace(seed.Title),
					Summary: strings.TrimSpace(seed.Summary),
					StartMS: seed.StartMS,
					EndMS:   seed.EndMS,
				})
			}
			data.chapters = chapters
		}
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

func (s *VideoQAService) beginRequest(owner context.Context, requestID string, isZoom bool, autoToolLoop bool) (context.Context, *videoQARequestState, func(), error) {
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
	if autoToolLoop {
		timeout = 120 * time.Second
	} else if isZoom {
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
	useAgentLoop := req.AutoToolLoop && !isZoom
	reqCtx, opState, finish, err := s.beginRequest(owner, req.RequestID, isZoom, useAgentLoop)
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

	// Fetch APIKeys solely for redaction (never logged).
	redactionKey := ""
	visionRedactionKey := ""
	modelUsed := ""
	if resolved, rErr := textAI.ResolveCapability(reqCtx, AICapabilityText); rErr == nil {
		redactionKey = resolved.APIKey
		modelUsed = resolved.Model
	}
	if resolvedVision, rvErr := textAI.ResolveCapability(reqCtx, AICapabilityVision); rvErr == nil {
		visionRedactionKey = resolvedVision.APIKey
	}
	secrets := make([]string, 0, 2)
	if redactionKey != "" {
		secrets = append(secrets, redactionKey)
	}
	if visionRedactionKey != "" && visionRedactionKey != redactionKey {
		secrets = append(secrets, visionRedactionKey)
	}

	startedAt := s.now()
	var (
		verified         *verifiedVideoQAResult
		toolSteps        []VideoQAToolStep
		usedVisualZoom   = isZoom
		visualFramesSent = 0
		contextRunes     = 0
		sentEventCount   = 0
		sentCueCount     = 0
		usedVisionRev    = ""
	)

	if useAgentLoop {
		loopRes, fallback, loopErr := s.runVideoQAAgentLoop(
			reqCtx,
			opState,
			textAI,
			zoomProvider,
			req,
			input,
			history,
			question,
			secrets,
		)
		if loopErr != nil {
			log.Printf("[VideoQA] agent loop failed video_id=%d context_mode=%s latency_ms=%d",
				req.VideoID, input.contextMode, s.now().Sub(startedAt).Milliseconds())
			return nil, loopErr
		}
		if !fallback && loopRes != nil {
			verified = loopRes.verified
			toolSteps = loopRes.toolSteps
			usedVisualZoom = loopRes.usedVisualZoom
			visualFramesSent = loopRes.visualFramesSent
			sentEventCount = loopRes.observedEventCount
			sentCueCount = loopRes.observedCueCount
			usedVisionRev = loopRes.visionRevision
			if loopRes.model != "" {
				modelUsed = loopRes.model
			}
		}
	}

	if verified == nil {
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
		if isZoom && visionRedactionKey != "" && visionRedactionKey != redactionKey {
			built.JSONText = strings.ReplaceAll(built.JSONText, visionRedactionKey, "[redacted-secret]")
		}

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
			usedVisionRev = req.VisualZoom.VisionRevision
		} else {
			rawReply, err = textAI.CompleteText(reqCtx, AIPurposeVideoQA, req.ProviderRevision, videoQAInstruction, built.JSONText, TextCompletionOpts{})
		}
		built.JSONText = "" // Release input context promptly.
		if err != nil {
			log.Printf("[VideoQA] call failed video_id=%d context_mode=%s used_zoom=%v latency_ms=%d",
				req.VideoID, input.contextMode, isZoom, s.now().Sub(startedAt).Milliseconds())
			return nil, err
		}

		verified, err = verifyVideoQAResponse(rawReply, req.VideoID, input.sourceVersion, input.durationMS, built.SentEvents, built.SentCues, zoomFrames, isZoom)
		if err != nil {
			return nil, err
		}
		usedVisualZoom = isZoom
		visualFramesSent = len(zoomFrames)
		contextRunes = built.Runes
		sentEventCount = len(built.SentEvents)
		sentCueCount = len(built.SentCues)
	}

	// Re-check grant & cancellation before publishing into memory session.
	if err := reqCtx.Err(); err != nil {
		return nil, err
	}
	if err := textAI.Validate(reqCtx, AIPurposeVideoQA, req.ProviderRevision); err != nil {
		return nil, err
	}
	if usedVisualZoom && usedVisionRev != "" && zoomProvider != nil {
		if err := zoomProvider.ValidateVisionGrant(reqCtx, AIPurposeVideoQAZoom, usedVisionRev); err != nil {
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

	log.Printf("[VideoQA] completed video_id=%d context_mode=%s context_runes=%d events=%d cues=%d tools=%d used_zoom=%v frames=%d citations=%d dropped=%d latency_ms=%d",
		req.VideoID, input.contextMode, contextRunes, sentEventCount, sentCueCount, len(toolSteps), usedVisualZoom, visualFramesSent, len(verified.Citations), verified.DroppedCitations, now.Sub(startedAt).Milliseconds())

	return &VideoQAAnswer{
		RequestID:           req.RequestID,
		SessionID:           sessionID,
		TurnID:              turnID,
		VideoID:             req.VideoID,
		SourceVersion:       input.sourceVersion,
		Answer:              verified.Answer,
		Grounded:            verified.Grounded,
		Citations:           verified.Citations,
		ToolSteps:           toolSteps,
		DroppedCitations:    verified.DroppedCitations,
		NeedsVisualZoom:     verified.NeedsVisualZoom,
		SuggestedZoomRanges: verified.SuggestedZoomRanges,
		EstimatedZoomFrames: verified.EstimatedZoomFrames,
		UsedVisualZoom:      usedVisualZoom,
		VisualFramesSent:    visualFramesSent,
		Model:               modelUsed,
		Notices:             verified.Notices,
		CreatedAt:           now,
	}, nil
}

type videoQAAgentLoopResult struct {
	verified           *verifiedVideoQAResult
	toolSteps          []VideoQAToolStep
	usedVisualZoom     bool
	visualFramesSent   int
	observedEventCount int
	observedCueCount   int
	visionRevision     string
	model              string
}

func (s *VideoQAService) runVideoQAAgentLoop(
	reqCtx context.Context,
	opState *videoQARequestState,
	textAI *TextAIService,
	zoomProvider VideoVisualZoomProvider,
	req AskVideoRequest,
	input *videoQAInputData,
	history []videoQATurnRecord,
	question string,
	secrets []string,
) (*videoQAAgentLoopResult, bool, error) {
	roots := knownLibraryRootPaths()

	visionAvailable := false
	visionRevision := ""
	if !req.DisableAutoVisualInspect && zoomProvider != nil {
		if vs, vsErr := zoomProvider.VisionStatus(reqCtx); vsErr == nil && vs != nil && vs.Available && vs.Revision != "" {
			if zoomProvider.ValidateVisionGrant(reqCtx, AIPurposeVideoQAZoom, vs.Revision) == nil {
				visionAvailable = true
				visionRevision = vs.Revision
			}
		}
	}

	observedEvents := map[int]TimelineEventView{}
	observedCues := map[int]chapterCue{}
	observedFrames := []ZoomFrame{} // metadata only (AtMS + Index); JPEG bytes are ALWAYS cleared immediately
	framesSpent := 0                // monotonic upload budget counter; NEVER rolled back on vision call errors
	toolSteps := []VideoQAToolStep{}
	modelUsed := ""

	initialContent := buildVideoQAAgentInitialContext(input, history, question, visionAvailable, secrets, roots)
	messages := []TextAIAgentMessage{
		{Role: "user", Content: initialContent},
	}
	tools := videoQAAgentTools()

	var verified *verifiedVideoQAResult
	for round := 0; round < videoQAAgentMaxToolRounds; round++ {
		if err := reqCtx.Err(); err != nil {
			return nil, false, err
		}
		if err := textAI.Validate(reqCtx, AIPurposeVideoQA, req.ProviderRevision); err != nil {
			if errors.Is(err, ErrTextAIDisabled) {
				return nil, false, ErrVideoQADisabled
			}
			return nil, false, err
		}

		turn, err := textAI.CompleteAgentTurn(
			reqCtx,
			AIPurposeVideoQA,
			req.ProviderRevision,
			videoQAAgentInstruction,
			messages,
			tools,
			AgentTurnOpts{
				Slot:       AICapabilityText,
				Timeout:    45 * time.Second,
				ToolChoice: "auto",
			},
		)
		if err != nil {
			if round == 0 && errors.Is(err, ErrTextAIToolsUnsupported) {
				return nil, true, nil
			}
			return nil, false, err
		}
		if turn.Model != "" {
			modelUsed = turn.Model
		}

		if len(turn.ToolCalls) == 0 {
			parsed, parseErr := parseAndVerifyVideoQAAnswer(
				turn.Content,
				req.VideoID,
				input.sourceVersion,
				input.durationMS,
				observedEvents,
				observedCues,
				observedFrames,
				len(observedFrames) > 0,
			)
			if round == 0 {
				if parseErr != nil {
					return nil, true, nil
				}
				if !parsed.Grounded && len(parsed.Citations) == 0 && (len(input.cues) > 0 || input.analysis != nil) {
					return nil, true, nil
				}
				verified = parsed
				break
			}
			if parseErr == nil {
				verified = parsed
				break
			}
			// Model responded with plain text after gathering tool evidence: request strict JSON once below.
			messages = append(messages, TextAIAgentMessage{Role: "assistant", Content: turn.Content})
			break
		}

		cappedCalls := turn.ToolCalls
		if len(cappedCalls) > videoQAAgentMaxCallsPerRound {
			cappedCalls = cappedCalls[:videoQAAgentMaxCallsPerRound]
		}
		messages = append(messages, TextAIAgentMessage{
			Role:      "assistant",
			Content:   turn.Content,
			ToolCalls: cappedCalls,
		})

		for _, call := range cappedCalls {
			if err := reqCtx.Err(); err != nil {
				return nil, false, err
			}
			stepStart := s.now()
			var (
				obsJSON string
				summary string
				count   int
			)
			switch strings.TrimSpace(call.Function.Name) {
			case "get_video_overview":
				obsJSON, count = executeQAGetOverview(input, visionAvailable, observedEvents, secrets, roots)
				summary = "影片概览"
			case "search_subtitles":
				obsJSON, summary, count = executeQASearchSubtitles(input, call.Function.Arguments, observedCues, secrets, roots)
			case "list_timeline_events":
				obsJSON, summary, count = executeQAListTimelineEvents(input, call.Function.Arguments, observedEvents, secrets, roots)
			case "inspect_video_frames":
				var fatalErr error
				obsJSON, summary, count, fatalErr = s.executeQAInspectVideoFrames(
					reqCtx,
					opState,
					zoomProvider,
					req,
					input,
					question,
					visionAvailable,
					visionRevision,
					call.Function.Arguments,
					&observedFrames,
					&framesSpent,
					secrets,
					roots,
				)
				if fatalErr != nil {
					return nil, false, fatalErr
				}
			default:
				obsJSON = `{"status":"unknown_tool","message":"仅支持 get_video_overview / search_subtitles / list_timeline_events / inspect_video_frames"}`
				summary = "忽略未知工具"
			}
			toolSteps = append(toolSteps, VideoQAToolStep{
				Tool:       strings.TrimSpace(call.Function.Name),
				Summary:    summary,
				Count:      count,
				DurationMS: s.now().Sub(stepStart).Milliseconds(),
			})
			messages = append(messages, TextAIAgentMessage{
				Role:       "tool",
				ToolCallID: call.ID,
				Name:       strings.TrimSpace(call.Function.Name),
				Content:    obsJSON,
			})
		}
	}

	if verified == nil {
		if err := reqCtx.Err(); err != nil {
			return nil, false, err
		}
		if err := textAI.Validate(reqCtx, AIPurposeVideoQA, req.ProviderRevision); err != nil {
			if errors.Is(err, ErrTextAIDisabled) {
				return nil, false, ErrVideoQADisabled
			}
			return nil, false, err
		}
		messages = append(messages, TextAIAgentMessage{
			Role:    "user",
			Content: "已收集完工具证据，请立即基于上述查证结果返回最终严格 JSON 回答，不要再调用工具。",
		})
		finalTurn, err := textAI.CompleteAgentTurn(
			reqCtx,
			AIPurposeVideoQA,
			req.ProviderRevision,
			videoQAAgentInstruction,
			messages,
			nil,
			AgentTurnOpts{
				Slot:    AICapabilityText,
				Timeout: 45 * time.Second,
			},
		)
		if err != nil {
			return nil, false, err
		}
		if finalTurn.Model != "" {
			modelUsed = finalTurn.Model
		}
		parsed, parseErr := parseAndVerifyVideoQAAnswer(
			finalTurn.Content,
			req.VideoID,
			input.sourceVersion,
			input.durationMS,
			observedEvents,
			observedCues,
			observedFrames,
			len(observedFrames) > 0,
		)
		if parseErr != nil {
			cleanedPlain := cleanQAText(sanitizeQAAgentText(finalTurn.Content, secrets, roots), videoQAMaxAnswerRunes, true)
			if cleanedPlain == "" {
				return nil, false, ErrTextAIOutput
			}
			verified = &verifiedVideoQAResult{
				Answer:    cleanedPlain,
				Grounded:  false,
				Citations: []VideoQACitation{},
				Notices:   []string{},
			}
		} else {
			verified = parsed
		}
	}

	usedZoom := framesSpent > 0
	return &videoQAAgentLoopResult{
		verified:           verified,
		toolSteps:          toolSteps,
		usedVisualZoom:     usedZoom,
		visualFramesSent:   framesSpent,
		observedEventCount: len(observedEvents),
		observedCueCount:   len(observedCues),
		visionRevision:     visionRevision,
		model:              modelUsed,
	}, false, nil
}

func (s *VideoQAService) executeQAInspectVideoFrames(
	reqCtx context.Context,
	opState *videoQARequestState,
	zoomProvider VideoVisualZoomProvider,
	req AskVideoRequest,
	input *videoQAInputData,
	question string,
	visionAvailable bool,
	visionRevision string,
	argsJSON string,
	observedFrames *[]ZoomFrame,
	framesSpent *int,
	secrets []string,
	roots []string,
) (obsJSON string, summary string, count int, fatalErr error) {
	if !visionAvailable || zoomProvider == nil || visionRevision == "" {
		out := map[string]any{
			"status":  "vision_unavailable",
			"message": "当前未配置视觉模型或未开启自动画面抽检，请直接根据字幕与时间线事件作答。",
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "视觉模型未配置", 0, nil
	}
	remaining := videoQAAgentMaxTotalFrames - *framesSpent
	if remaining <= 0 {
		out := map[string]any{
			"status":  "frame_budget_exhausted",
			"message": "已达到本次问答的最高抽帧预算（6 帧），请直接基于已有证据给出回答。",
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "已达抽帧上限", 0, nil
	}
	if input.durationMS <= 0 {
		out := map[string]any{
			"status":  "vision_unavailable",
			"message": "影片时长未知，无法按时间戳抽检画面。",
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "片长未知", 0, nil
	}

	var args struct {
		StartMS    int64  `json:"start_ms"`
		EndMS      int64  `json:"end_ms"`
		FrameCount int    `json:"frame_count"`
		Reason     string `json:"reason"`
	}
	_ = json.Unmarshal([]byte(strings.TrimSpace(argsJSON)), &args)

	startMS := args.StartMS
	endMS := args.EndMS
	if startMS < 0 {
		startMS = 0
	}
	if startMS >= input.durationMS {
		startMS = max(int64(0), input.durationMS-5000)
	}
	if endMS <= startMS {
		endMS = min(input.durationMS, startMS+10_000)
	}
	if endMS > input.durationMS {
		endMS = input.durationMS
	}
	if endMS <= startMS {
		startMS = max(int64(0), endMS-1000)
	}
	if endMS <= startMS {
		out := map[string]any{
			"status":  "invalid_range",
			"message": "画面抽检时间区间无效。",
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "抽检区间无效", 0, nil
	}

	wantFrames := args.FrameCount
	if wantFrames <= 0 {
		wantFrames = 2
	}
	if wantFrames > videoQAAgentMaxFramesPerCall {
		wantFrames = videoQAAgentMaxFramesPerCall
	}
	if wantFrames > remaining {
		wantFrames = remaining
	}

	if err := zoomProvider.ValidateVisionGrant(reqCtx, AIPurposeVideoQAZoom, visionRevision); err != nil {
		out := map[string]any{
			"status":  "vision_unavailable",
			"message": "视觉模型配置已变化，暂无法抽检画面，请基于文本证据作答。",
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "视觉授权已变化", 0, nil
	}

	s.mu.Lock()
	opState.isZoom = true
	s.mu.Unlock()

	frames, err := zoomProvider.ExtractZoomFrames(reqCtx, VisualZoomExtractRequest{
		VideoID:       req.VideoID,
		SourceVersion: input.sourceVersion,
		Intervals:     []TimeIntervalMS{{StartMS: startMS, EndMS: endMS}},
		MaxFrames:     wantFrames,
		MaxWidth:      768,
	})
	if err != nil {
		if reqCtx.Err() != nil {
			return "", "", 0, reqCtx.Err()
		}
		if errors.Is(err, ErrContentAnalysisSourceChanged) {
			return "", "", 0, ErrBookmarkSourceChanged
		}
		out := map[string]any{
			"status":  "frame_extract_failed",
			"message": "未能提取该时段画面，请基于字幕或时间线作答。",
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "抽帧失败", 0, nil
	}
	defer zeroZoomFrames(frames)

	if len(frames) == 0 {
		out := map[string]any{
			"status":  "frame_extract_failed",
			"message": "未能提取到有效画面帧。",
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "无有效帧", 0, nil
	}
	if len(frames) > remaining {
		zeroZoomFrames(frames[remaining:])
		frames = frames[:remaining]
	}

	baseIdx := len(*observedFrames)
	frameMeta := make([]map[string]any, 0, len(frames))
	for i := range frames {
		globalID := baseIdx + i + 1
		frames[i].Index = globalID
		atMS := frames[i].AtMS
		if atMS < 0 {
			atMS = 0
		}
		if atMS > input.durationMS {
			atMS = input.durationMS
		}
		*observedFrames = append(*observedFrames, ZoomFrame{
			Index: globalID,
			AtMS:  atMS,
		})
		frameMeta = append(frameMeta, map[string]any{
			"frame_id":  globalID,
			"at_ms":     atMS,
			"timestamp": formatQATimestamp(atMS),
		})
	}

	inspectPayloadObj := map[string]any{
		"question": sanitizeQAAgentText(question, secrets, roots),
		"reason":   truncateSemanticRunes(sanitizeQAAgentText(strings.TrimSpace(args.Reason), secrets, roots), 200),
		"frames":   frameMeta,
	}
	inspectPayloadRaw, _ := json.Marshal(inspectPayloadObj)
	inspectPayload := sanitizeQAAgentText(string(inspectPayloadRaw), secrets, roots)

	// Account for uploaded frames BEFORE sending to CompleteZoomVision and never roll back framesSpent.
	*framesSpent += len(frames)

	visionReply, vErr := zoomProvider.CompleteZoomVision(reqCtx, VisualZoomVisionRequest{
		Purpose:     AIPurposeVideoQAZoom,
		Revision:    visionRevision,
		Instruction: videoQAFrameInspectInstruction,
		TextPayload: inspectPayload,
		Frames:      frames,
		TimeoutSec:  60,
	})
	// Immediately wipe JPEG frame bytes from memory right after vision call returns.
	zeroZoomFrames(frames)

	if vErr != nil {
		*observedFrames = (*observedFrames)[:baseIdx]
		if reqCtx.Err() != nil {
			return "", "", 0, reqCtx.Err()
		}
		out := map[string]any{
			"status":                 "vision_unavailable",
			"message":                "视觉模型本次未能返回观察结果，请基于字幕与时间线作答。",
			"remaining_frame_budget": max(0, videoQAAgentMaxTotalFrames-*framesSpent),
		}
		return marshalBoundedQAToolJSON(out, secrets, roots), "视觉分析不可用", 0, nil
	}

	sanitizedReply := truncateSemanticRunes(sanitizeQAAgentText(visionReply, secrets, roots), 3600)
	var structuredObs any
	if err := json.Unmarshal([]byte(sanitizedReply), &structuredObs); err != nil {
		structuredObs = sanitizedReply
	}
	out := map[string]any{
		"status":                 "ok",
		"frames":                 frameMeta,
		"observation":            structuredObs,
		"remaining_frame_budget": max(0, videoQAAgentMaxTotalFrames-*framesSpent),
	}
	stepSummary := fmt.Sprintf("抽检 %s–%s 画面 %d 帧", formatQATimestamp(startMS), formatQATimestamp(endMS), len(frameMeta))
	return marshalBoundedQAToolJSON(out, secrets, roots), stepSummary, len(frameMeta), nil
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
