package services

import (
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"math"
	"strings"
	"time"
	"video-master/database"
	"video-master/models"
)

const (
	aiTagAgentMaxDecisions    = 4
	aiTagMaxZoomIntervals     = 3
	aiTagMaxZoomFramesPerStep = 6
)

func (s *AITaggingService) runAgentEvidenceLoop(
	ctx context.Context,
	video models.Video,
	tags []models.Tag,
	evidence AITaggingEvidence,
	fingerprint string,
	config AITaggingConfig,
	client AITaggingAIClient,
) (AITaggingEvidence, error) {
	ev, _, err := s.runAgentEvidenceLoopWithSource(ctx, video, tags, evidence, fingerprint, "", config, client, nil)
	return ev, err
}

func (s *AITaggingService) runAgentEvidenceLoopWithSource(
	ctx context.Context,
	video models.Video,
	tags []models.Tag,
	evidence AITaggingEvidence,
	fingerprint string,
	sourceVersion string,
	config AITaggingConfig,
	client AITaggingAIClient,
	visionProvider func() (AITaggingAIClient, string),
) (AITaggingEvidence, AITaggingAIClient, error) {
	attempt, err := s.currentAttempt(video.ID)
	if err != nil {
		return evidence, client, err
	}
	decisionClient, supportsDecisions := client.(AITaggingDecisionClient)
	observations := make([]AITagAgentObservation, 0, aiTagAgentMaxDecisions)
	extraFramesUsed := 0
	transcriptUsed := false
	sameSourceUsed := false
	maxExtraFrames := normalizeAITaggingMaxExtraFrames(config.MaxExtraFrames)

	for round := 1; round <= aiTagAgentMaxDecisions; round++ {
		startedAt := time.Now()
		decision := AITagAgentDecision{Action: models.AITagAgentActionFinalize}
		if supportsDecisions {
			decision, err = decisionClient.DecideNextAction(ctx, AITagAgentDecisionRequest{
				Video: video, ExistingTags: tags, Evidence: evidence, Observations: observations,
				Round: round, MaxRounds: aiTagAgentMaxDecisions,
				RemainingExtraFrames: maxExtraFrames - extraFramesUsed,
				TranscriptUsed:       transcriptUsed, SameSourceUsed: sameSourceUsed,
			})
			if err != nil {
				return evidence, client, err
			}
		}

		step := models.AITagAgentStep{
			VideoID: video.ID, EvidenceFingerprint: fingerprint, Attempt: attempt, Round: round,
			Action: decision.Action, RequestedCount: decision.RequestedFrameCount,
			ToolStatus: models.AITagToolStatusNotRun,
		}
		if attribution := aiRunAttributionFromContext(ctx); attribution.RunID != 0 {
			step.RunID = &attribution.RunID
		}
		if !supportsDecisions {
			step.FinishReason = "client_without_agent_support"
			step.DurationMS = time.Since(startedAt).Milliseconds()
			return evidence, client, s.persistAgentStep(step)
		}
		if decision.Action != models.AITagAgentActionMoreFrames && (decision.RequestedFrameCount != 0 || len(decision.TargetIntervals) > 0) {
			code := "unexpected_frame_count"
			if decision.RequestedFrameCount == 0 && len(decision.TargetIntervals) > 0 {
				code = "unexpected_zoom_intervals"
			}
			step.ToolStatus = models.AITagToolStatusRejected
			step.ObservationCode = code
			if round == aiTagAgentMaxDecisions {
				step.FinishReason = "decision_budget_exhausted"
			}
			step.DurationMS = time.Since(startedAt).Milliseconds()
			if err := s.persistAgentStep(step); err != nil {
				return evidence, client, err
			}
			if step.FinishReason != "" {
				return evidence, client, nil
			}
			observations = append(observations, AITagAgentObservation{
				Tool: decision.Action, Status: models.AITagToolStatusRejected,
				Code: code, RequestedCount: decision.RequestedFrameCount,
			})
			continue
		}
		if decision.Action == models.AITagAgentActionFinalize {
			step.FinishReason = "model_finalize"
			step.DurationMS = time.Since(startedAt).Milliseconds()
			return evidence, client, s.persistAgentStep(step)
		}
		if round == aiTagAgentMaxDecisions {
			step.ToolStatus = models.AITagToolStatusRejected
			step.ObservationCode = "decision_budget_exhausted"
			step.FinishReason = "decision_budget_exhausted"
			step.DurationMS = time.Since(startedAt).Milliseconds()
			return evidence, client, s.persistAgentStep(step)
		}

		observation := AITagAgentObservation{Tool: decision.Action, RequestedCount: decision.RequestedFrameCount}
		switch decision.Action {
		case models.AITagAgentActionMoreFrames:
			remaining := maxExtraFrames - extraFramesUsed
			if decision.RequestedFrameCount <= 0 {
				observation.Status = models.AITagToolStatusRejected
				observation.Code = "invalid_frame_count"
			} else if decision.RequestedFrameCount > remaining {
				observation.Status = models.AITagToolStatusRejected
				observation.Code = "extra_frame_budget_exceeded"
			} else if len(decision.TargetIntervals) > 0 {
				durationMS := evidence.DurationMS
				if durationMS <= 0 && video.Duration > 0 {
					durationMS = int64(math.Round(video.Duration * 1000))
				}
				if !validAITagZoomIntervals(decision.TargetIntervals, durationMS) {
					observation.Status = models.AITagToolStatusRejected
					observation.Code = "invalid_zoom_interval"
				} else {
					want := decision.RequestedFrameCount
					if want > aiTagMaxZoomFramesPerStep {
						want = aiTagMaxZoomFramesPerStep
					}
					frames, warnings := s.extractTargetedZoomFrames(ctx, video, sourceVersion, decision.TargetIntervals, want, len(evidence.Frames)+1)
					evidence.Frames = append(evidence.Frames, frames...)
					evidence.Warnings = append(evidence.Warnings, warnings...)
					extraFramesUsed += len(frames)
					observation.ActualCount = len(frames)
					switch {
					case len(frames) == want:
						observation.Status = models.AITagToolStatusSuccess
						observation.Code = "interval_frames_collected"
					case len(frames) > 0:
						observation.Status = models.AITagToolStatusPartial
						observation.Code = "interval_frames_partial"
					default:
						observation.Status = models.AITagToolStatusFailed
						observation.Code = "interval_frames_failed"
					}
				}
			} else {
				frames, warnings := s.collectAdditionalFramesWithSlot(ctx, video, evidence.Frames, decision.RequestedFrameCount)
				evidence.Frames = append(evidence.Frames, frames...)
				evidence.Warnings = append(evidence.Warnings, warnings...)
				extraFramesUsed += len(frames)
				observation.ActualCount = len(frames)
				switch {
				case len(frames) == decision.RequestedFrameCount:
					observation.Status = models.AITagToolStatusSuccess
					observation.Code = "additional_frames_collected"
				case len(frames) > 0:
					observation.Status = models.AITagToolStatusPartial
					observation.Code = "additional_frames_partial"
				default:
					observation.Status = models.AITagToolStatusFailed
					observation.Code = "additional_frames_failed"
				}
			}

			if evidence.AnalysisReused && len(evidence.Frames) > 0 && visionProvider != nil {
				if vc, _ := visionProvider(); vc != nil && vc != client {
					client = vc
					decisionClient, supportsDecisions = client.(AITaggingDecisionClient)
				}
			}

		case models.AITagAgentActionTranscript:
			if transcriptUsed {
				observation.Status = models.AITagToolStatusRejected
				observation.Code = "transcript_already_requested"
			} else if strings.TrimSpace(evidence.SubtitleText) != "" {
				transcriptUsed = true
				observation.Status = models.AITagToolStatusRejected
				observation.Code = "subtitle_already_available"
			} else {
				transcriptUsed = true
				if s.transcript == nil {
					observation.Status = models.AITagToolStatusFailed
					observation.Code = "temporary_transcript_unavailable"
				} else {
					transcript, transcriptErr := s.transcript.GenerateTemporaryTranscript(ctx, video, config.SubtitleCharLimit)
					if transcriptErr != nil {
						observation.Status = models.AITagToolStatusFailed
						observation.Code = "temporary_transcript_failed"
					} else {
						evidence.SubtitleText = transcript.Text
						evidence.SubtitleTemporary = true
						if evidence.AdditionalProperties == nil {
							evidence.AdditionalProperties = map[string]string{}
						}
						evidence.AdditionalProperties["temporary_transcript_engine"] = transcript.Engine
						evidence.AdditionalProperties["temporary_transcript_language"] = transcript.DetectedLang
						observation.Status = models.AITagToolStatusSuccess
						observation.Code = "temporary_transcript_collected"
					}
				}
			}

		case models.AITagAgentActionFindSameSource:
			if sameSourceUsed {
				observation.Status = models.AITagToolStatusRejected
				observation.Code = "same_source_already_requested"
			} else {
				sameSourceUsed = true
				if s.sameSource == nil {
					observation.Status = models.AITagToolStatusFailed
					observation.Code = "same_source_unavailable"
				} else {
					sameSourceClient := client
					if evidence.AnalysisReused && len(evidence.Frames) == 0 && visionProvider != nil {
						if vc, _ := visionProvider(); vc != nil {
							sameSourceClient = vc
						}
					}
					sameSourceEvidence, sameSourceErr := s.sameSource.FindSameSource(ctx, video, sameSourceClient)
					if sameSourceErr != nil {
						var fatalErr *AITaggingFatalError
						if errors.As(sameSourceErr, &fatalErr) {
							return evidence, client, fatalErr
						}
						observation.Status = models.AITagToolStatusFailed
						observation.Code = "same_source_failed"
					} else {
						if evidence.AdditionalProperties == nil {
							evidence.AdditionalProperties = map[string]string{}
						}
						evidence.AdditionalProperties["same_source_evidence"] = sameSourceEvidence.Summary
						observation.ActualCount = len(sameSourceEvidence.Relations)
						observation.Status = models.AITagToolStatusSuccess
						observation.Code = "same_source_checked"
					}
				}
			}

		default:
			return evidence, client, fmt.Errorf("unsupported AI agent action %q", decision.Action)
		}

		step.ActualCount = observation.ActualCount
		step.ToolStatus = observation.Status
		step.ObservationCode = observation.Code
		step.DurationMS = time.Since(startedAt).Milliseconds()
		if err := s.persistAgentStep(step); err != nil {
			return evidence, client, err
		}
		observations = append(observations, observation)
	}
	return evidence, client, nil
}

func (s *AITaggingService) currentAttempt(videoID uint) (int, error) {
	var state models.AITaggingState
	if err := database.DB.Select("attempt_count").Where("video_id = ?", videoID).First(&state).Error; err != nil {
		return 0, err
	}
	if state.AttemptCount <= 0 {
		return 0, fmt.Errorf("AI tagging state has invalid attempt count")
	}
	return state.AttemptCount, nil
}

func validAITagZoomIntervals(intervals []AITagZoomInterval, durationMS int64) bool {
	if len(intervals) == 0 || len(intervals) > aiTagMaxZoomIntervals {
		return false
	}
	for _, iv := range intervals {
		if iv.StartMS < 0 || iv.EndMS <= iv.StartMS {
			return false
		}
		if durationMS > 0 && iv.EndMS > durationMS {
			return false
		}
	}
	return true
}

func (s *AITaggingService) extractTargetedZoomFrames(
	ctx context.Context,
	video models.Video,
	sourceVersion string,
	intervals []AITagZoomInterval,
	maxFrames int,
	startIndex int,
) ([]AITaggingFrame, []string) {
	zoom := s.visualZoomProvider()
	if zoom != nil {
		reqIntervals := make([]TimeIntervalMS, 0, len(intervals))
		for _, iv := range intervals {
			reqIntervals = append(reqIntervals, TimeIntervalMS{StartMS: iv.StartMS, EndMS: iv.EndMS})
		}
		zoomFrames, err := zoom.ExtractZoomFrames(ctx, VisualZoomExtractRequest{
			VideoID:       video.ID,
			SourceVersion: sourceVersion,
			Intervals:     reqIntervals,
			MaxFrames:     maxFrames,
			MaxWidth:      aiTaggingZoomFrameMaxWidth,
		})
		defer zeroZoomFrames(zoomFrames)
		if err != nil {
			return nil, []string{"zoom frame extraction failed"}
		}
		frames := make([]AITaggingFrame, 0, len(zoomFrames))
		for _, zf := range zoomFrames {
			if len(zf.JPEG) == 0 {
				continue
			}
			mime := strings.TrimSpace(zf.MimeType)
			if mime == "" {
				mime = "image/jpeg"
			}
			frames = append(frames, AITaggingFrame{
				MimeType: mime,
				DataURL:  "data:" + mime + ";base64," + base64.StdEncoding.EncodeToString(zf.JPEG),
				Index:    startIndex + len(frames),
				Position: float64(zf.AtMS) / 1000.0,
			})
		}
		return frames, nil
	}
	return s.extractor.CollectFramesInIntervals(ctx, video, s.mediaWorkSlot(), sourceVersion, intervals, maxFrames, startIndex)
}

func (s *AITaggingService) collectAdditionalFramesWithSlot(ctx context.Context, video models.Video, existing []AITaggingFrame, count int) ([]AITaggingFrame, []string) {
	if slot := s.mediaWorkSlot(); slot != nil {
		if err := slot.Acquire(ctx); err != nil {
			return nil, []string{"additional frame sampling cancelled"}
		}
		defer slot.Release()
	}
	return s.extractor.CollectAdditionalFrames(ctx, video, existing, count)
}

func (s *AITaggingService) persistAgentStep(step models.AITagAgentStep) error {
	return database.DB.Create(&step).Error
}
