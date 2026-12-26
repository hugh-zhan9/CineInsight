package services

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"unicode"
	"unicode/utf8"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	maxStructuredFacetTagRunes       = 32
	maxStructuredFacetNamespaceRunes = 64
	maxAITagEvidenceTimestamps       = 5
)

var (
	ErrStructuredFacetNameInvalid      = errors.New("structured_facet_name_invalid")
	ErrStructuredFacetNamespaceInvalid = errors.New("structured_facet_namespace_invalid")
)

type structuredFacetSpec struct {
	Key         string
	Namespace   string
	MaxPerVideo int
}

var structuredFacetSpecs = []structuredFacetSpec{
	{Key: "genre", Namespace: "题材", MaxPerVideo: 3},
	{Key: "setting", Namespace: "场景", MaxPerVideo: 4},
	{Key: "mood", Namespace: "氛围", MaxPerVideo: 3},
	{Key: "subject_traits", Namespace: "人物特征", MaxPerVideo: 4},
	{Key: "content_highlight", Namespace: "内容看点", MaxPerVideo: 4},
	{Key: "visual_style", Namespace: "画质特征", MaxPerVideo: 3},
}

var structuredFacetSpecByKey = func() map[string]structuredFacetSpec {
	m := make(map[string]structuredFacetSpec, len(structuredFacetSpecs))
	for _, spec := range structuredFacetSpecs {
		m[spec.Key] = spec
	}
	return m
}()

// structuredFacetNamespace maps a model-provided facet_key to its locked CineInsight Tag.Namespace
// and per-video candidate cap.
func structuredFacetNamespace(facetKey string) (namespace string, maxPerVideo int, ok bool) {
	spec, found := structuredFacetSpecByKey[strings.ToLower(strings.TrimSpace(facetKey))]
	if !found {
		return "", 0, false
	}
	return spec.Namespace, spec.MaxPerVideo, true
}

// normalizeStructuredFacetNamespace validates a Tag.Namespace for structured-facet promotion.
// It hard-rejects system/person namespaces ("人物", "自动"), control chars, slashes, and oversize names.
func normalizeStructuredFacetNamespace(raw string) (string, error) {
	ns := strings.TrimSpace(raw)
	if ns == "" {
		return "", nil
	}
	if !utf8.ValidString(ns) {
		return "", fmt.Errorf("%w: 分类名包含无效编码", ErrStructuredFacetNamespaceInvalid)
	}
	if utf8.RuneCountInString(ns) > maxStructuredFacetNamespaceRunes {
		return "", fmt.Errorf("%w: 分类名不能超过 %d 个字符", ErrStructuredFacetNamespaceInvalid, maxStructuredFacetNamespaceRunes)
	}
	for _, r := range ns {
		if unicode.IsControl(r) || r == '/' || r == '\\' {
			return "", fmt.Errorf("%w: 分类名包含不允许的字符", ErrStructuredFacetNamespaceInvalid)
		}
	}
	if ns == personTagNamespace {
		return "", fmt.Errorf("%w: 人物是人名专用分类，不能作为结构化标签分类", ErrStructuredFacetNamespaceInvalid)
	}
	if ns == automaticTagNamespace {
		return "", fmt.Errorf("%w: 自动是系统分类，不能手动分配", ErrStructuredFacetNamespaceInvalid)
	}
	return ns, nil
}

// validateSuggestedTagName validates a candidate new tag name before persistence or promotion.
func validateSuggestedTagName(raw string) (string, error) {
	name := strings.TrimSpace(raw)
	if name == "" {
		return "", fmt.Errorf("%w: 标签名不能为空", ErrStructuredFacetNameInvalid)
	}
	if !utf8.ValidString(name) {
		return "", fmt.Errorf("%w: 标签名包含无效编码", ErrStructuredFacetNameInvalid)
	}
	if utf8.RuneCountInString(name) > maxStructuredFacetTagRunes {
		return "", fmt.Errorf("%w: 标签名不能超过 %d 个字符", ErrStructuredFacetNameInvalid, maxStructuredFacetTagRunes)
	}
	for _, r := range name {
		if unicode.IsControl(r) || r == '/' || r == '\\' {
			return "", fmt.Errorf("%w: 标签名包含不允许的字符", ErrStructuredFacetNameInvalid)
		}
	}
	norm := normalizeAITagName(name)
	if norm == "" || norm == normalizeAITagName(ShortVideoTagName) || norm == normalizeAITagName(LowResolutionTagName) {
		return "", fmt.Errorf("%w: 不能使用系统自动标签名", ErrStructuredFacetNameInvalid)
	}
	return name, nil
}

// ApproveStructuredFacetRequest promotes a pending structured_facet candidate (optionally editing
// its name or namespace) into an official Tag and links it to the video in one transaction.
type ApproveStructuredFacetRequest struct {
	CandidateID       uint   `json:"candidate_id"`
	OverrideName      string `json:"override_name,omitempty"`
	OverrideNamespace string `json:"override_namespace,omitempty"`
}

func resolveEvidenceTimestampsMS(seqs []int, events []TimelineEventView, durationMS int64) []int64 {
	if len(seqs) == 0 || len(events) == 0 {
		return nil
	}
	bySeq := make(map[int]TimelineEventView, len(events))
	for _, ev := range events {
		if ev.EventSeq > 0 {
			bySeq[ev.EventSeq] = ev
		}
	}
	seen := make(map[int64]struct{}, maxAITagEvidenceTimestamps)
	out := make([]int64, 0, minInt(len(seqs), maxAITagEvidenceTimestamps))
	for _, seq := range seqs {
		ev, ok := bySeq[seq]
		if !ok {
			continue
		}
		ms := ev.RepresentativeMS
		if ms < 0 || (ev.EndMS > ev.StartMS && (ms < ev.StartMS || ms >= ev.EndMS)) {
			if ev.StartMS >= 0 && (ev.EndMS <= 0 || ev.StartMS < ev.EndMS) {
				ms = ev.StartMS
			} else {
				continue
			}
		}
		if durationMS > 0 && ms > durationMS {
			continue
		}
		if _, dup := seen[ms]; dup {
			continue
		}
		seen[ms] = struct{}{}
		out = append(out, ms)
		if len(out) >= maxAITagEvidenceTimestamps {
			break
		}
	}
	return out
}

func mergeEvidenceTimestampsMS(base, incoming []int64) []int64 {
	if len(base) == 0 && len(incoming) == 0 {
		return nil
	}
	seen := make(map[int64]struct{}, maxAITagEvidenceTimestamps)
	out := make([]int64, 0, maxAITagEvidenceTimestamps)
	appendUnique := func(values []int64) {
		for _, v := range values {
			if v < 0 {
				continue
			}
			if _, dup := seen[v]; dup {
				continue
			}
			seen[v] = struct{}{}
			out = append(out, v)
			if len(out) >= maxAITagEvidenceTimestamps {
				return
			}
		}
	}
	appendUnique(base)
	if len(out) < maxAITagEvidenceTimestamps {
		appendUnique(incoming)
	}
	return out
}

func marshalEvidenceTimestampsJSON(ts []int64) string {
	if len(ts) == 0 {
		return "[]"
	}
	if len(ts) > maxAITagEvidenceTimestamps {
		ts = ts[:maxAITagEvidenceTimestamps]
	}
	raw, err := json.Marshal(ts)
	if err != nil {
		return "[]"
	}
	return string(raw)
}

func parseEvidenceTimestampsJSON(raw string) []int64 {
	raw = strings.TrimSpace(raw)
	if raw == "" || raw == "[]" {
		return nil
	}
	var values []int64
	if err := json.Unmarshal([]byte(raw), &values); err != nil {
		return nil
	}
	return mergeEvidenceTimestampsMS(nil, values)
}

func parseAnalysisReusedFromSourceSummary(raw string) bool {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return false
	}
	var parsed struct {
		AnalysisReused bool `json:"analysis_reused"`
	}
	if err := json.Unmarshal([]byte(raw), &parsed); err != nil {
		return false
	}
	return parsed.AnalysisReused
}

func normalizeAITagCandidateKind(kind string) string {
	if strings.TrimSpace(kind) == models.AITagCandidateKindStructuredFacet {
		return models.AITagCandidateKindStructuredFacet
	}
	return models.AITagCandidateKindExisting
}

// bindPendingStructuredFacetsInTx upgrades any library-wide pending unmatched structured_facet
// candidates matching tag's normalized name so they bind to the newly created/restored official tag
// and become immediately eligible for standard batch approval.
func bindPendingStructuredFacetsInTx(tx *gorm.DB, tag models.Tag, excludeCandidateID uint) error {
	if !isAITagEligible(tag) || tag.ID == 0 {
		return nil
	}
	norm := normalizeAITagName(tag.Name)
	if norm == "" {
		return nil
	}
	query := tx.Model(&models.AITagCandidate{}).
		Where("status = ? AND candidate_kind = ? AND matched_tag_id IS NULL AND normalized_name = ?",
			models.AITagCandidateStatusPending, models.AITagCandidateKindStructuredFacet, norm)
	if excludeCandidateID != 0 {
		query = query.Where("id <> ?", excludeCandidateID)
	}
	return query.Updates(map[string]interface{}{
		"matched_tag_id":      tag.ID,
		"suggested_name":      tag.Name,
		"suggested_namespace": strings.TrimSpace(tag.Namespace),
	}).Error
}

// ApproveStructuredFacetCandidate explicitly promotes a pending structured_facet candidate into an
// official tag (reusing an active eligible tag or creating/restoring one in the target namespace),
// binds matching library-wide pending suggestions, and links the tag to the candidate's video.
func (s *AITaggingService) ApproveStructuredFacetCandidate(ctx context.Context, req ApproveStructuredFacetRequest) (*AITaggingReviewItem, error) {
	if req.CandidateID == 0 {
		return nil, gorm.ErrRecordNotFound
	}
	if ctx == nil {
		ctx = context.Background()
	}
	var approved models.AITagCandidate
	err := database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		var candidate models.AITagCandidate
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ?", req.CandidateID).First(&candidate).Error; err != nil {
			return err
		}
		if err := activeVideoExistsInTx(tx, candidate.VideoID); err != nil {
			return err
		}
		if candidate.Status == models.AITagCandidateStatusSuperseded {
			return ErrAITagCandidateSuperseded
		}
		if candidate.Status != models.AITagCandidateStatusPending {
			return ErrAITagCandidateNotPending
		}
		if candidate.Confidence != models.AITagConfidenceHigh && candidate.Confidence != models.AITagConfidenceMedium {
			return ErrAITagCandidateNotApprovable
		}

		overrideName := strings.TrimSpace(req.OverrideName)
		overrideNamespace := strings.TrimSpace(req.OverrideNamespace)

		finalNameRaw := candidate.SuggestedName
		if overrideName != "" {
			finalNameRaw = overrideName
		}
		finalName, err := validateSuggestedTagName(finalNameRaw)
		if err != nil {
			return err
		}
		finalNamespaceRaw := candidate.SuggestedNamespace
		if overrideNamespace != "" {
			finalNamespaceRaw = overrideNamespace
		}
		finalNamespace, err := normalizeStructuredFacetNamespace(finalNamespaceRaw)
		if err != nil {
			return err
		}

		var officialTag models.Tag
		libraryChanged := false
		if candidate.MatchedTagID != nil && overrideName == "" && overrideNamespace == "" {
			tagID, resolveErr := s.resolveOfficialTagInTx(tx, candidate)
			if resolveErr != nil {
				return resolveErr
			}
			if err := tx.First(&officialTag, tagID).Error; err != nil {
				return err
			}
		} else {
			tag, createErr := createTagInTx(tx, finalName, "", &finalNamespace)
			if errors.Is(createErr, ErrTagExists) && tag != nil {
				if !isAITagEligible(*tag) {
					return ErrAITagCandidateTagUnavailable
				}
				officialTag = *tag
			} else if createErr != nil {
				return createErr
			} else {
				if !isAITagEligible(*tag) {
					return ErrAITagCandidateTagUnavailable
				}
				officialTag = *tag
				libraryChanged = true
			}
		}

		if err := bindPendingStructuredFacetsInTx(tx, officialTag, candidate.ID); err != nil {
			return err
		}

		if err := tx.Exec(`INSERT INTO video_tags(video_id, tag_id) VALUES (?, ?) ON CONFLICT DO NOTHING`, candidate.VideoID, officialTag.ID).Error; err != nil {
			return err
		}

		now := s.now()
		tagNorm := normalizeAITagName(officialTag.Name)
		origNorm := normalizeAITagName(candidate.NormalizedName)
		result := tx.Model(&models.AITagCandidate{}).
			Where("id = ? AND status = ?", candidate.ID, models.AITagCandidateStatusPending).
			Updates(map[string]interface{}{
				"matched_tag_id":      officialTag.ID,
				"suggested_name":      officialTag.Name,
				"normalized_name":     tagNorm,
				"suggested_namespace": strings.TrimSpace(officialTag.Namespace),
				"status":              models.AITagCandidateStatusApproved,
				"approved_at":         &now,
			})
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return ErrAITagCandidateNotPending
		}

		approvalRecord := models.AITagApprovalRecord{
			VideoID:     candidate.VideoID,
			TagID:       officialTag.ID,
			CandidateID: candidate.ID,
		}
		if err := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&approvalRecord).Error; err != nil {
			return err
		}

		// Supersede duplicate pending candidates for the same video/tag (or original unmatched norm).
		norms := []string{tagNorm}
		if origNorm != "" && origNorm != tagNorm {
			norms = append(norms, origNorm)
		}
		if err := tx.Model(&models.AITagCandidate{}).
			Where("video_id = ? AND id <> ? AND status = ?", candidate.VideoID, candidate.ID, models.AITagCandidateStatusPending).
			Where("matched_tag_id = ? OR (candidate_kind = ? AND matched_tag_id IS NULL AND normalized_name IN ?)",
				officialTag.ID, models.AITagCandidateKindStructuredFacet, norms).
			Updates(map[string]interface{}{
				"status":     models.AITagCandidateStatusSuperseded,
				"updated_at": now,
			}).Error; err != nil {
			return err
		}

		if libraryChanged {
			if err := resetAITaggingAfterLibraryChange(tx); err != nil {
				return err
			}
		}

		approved = candidate
		tagIDCopy := officialTag.ID
		approved.MatchedTagID = &tagIDCopy
		approved.SuggestedName = officialTag.Name
		approved.NormalizedName = tagNorm
		approved.SuggestedNamespace = strings.TrimSpace(officialTag.Namespace)
		approved.Status = models.AITagCandidateStatusApproved
		approved.ApprovedAt = &now
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err := database.DB.WithContext(ctx).Preload("Video").Preload("Video.Tags").Preload("MatchedTag").First(&approved, req.CandidateID).Error; err != nil {
		return nil, err
	}
	item := aiTagCandidateReviewItem(approved)
	return &item, nil
}
