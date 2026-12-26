package services

import (
	"testing"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
)

func TestCleanupStatusDoesNotExposeUnreviewedCacheWhenDecisionReadFails(t *testing.T) {
	setupCleanupServiceTestDB(t)
	analysis := &CleanupAnalysis{NearDuplicateGroups: []CleanupDuplicateGroup{{Original: models.Video{ID: 1}, Candidates: []models.Video{{ID: 2}}}}}
	svc := &CleanupService{status: CleanupStatus{Completed: true, Analysis: analysis}}
	if err := database.DB.Migrator().DropTable(&models.NearDuplicateDismissal{}); err != nil {
		t.Fatal(err)
	}
	if got := svc.Status(); got.Error == "" || got.Analysis != nil {
		t.Fatalf("decision read failure must not restore candidates: %+v", got)
	}
	if svc.status.Analysis != analysis {
		t.Fatal("temporary read error discarded cached analysis")
	}
}

func TestCleanupReviewSplitsConflictingGroupWithoutMutatingCache(t *testing.T) {
	group := CleanupDuplicateGroup{Original: models.Video{ID: 1}, Candidates: []models.Video{{ID: 2}, {ID: 3}, {ID: 4}}}
	denied := map[[2]uint]struct{}{{1, 2}: {}, {1, 4}: {}, {2, 3}: {}, {3, 4}: {}}
	groups := splitReviewedCleanupGroup(group, denied)
	if len(groups) != 2 || groups[0].Original.ID != 1 || groups[0].Candidates[0].ID != 3 || groups[1].Original.ID != 2 || groups[1].Candidates[0].ID != 4 {
		t.Fatalf("unreviewed pairs were lost or denied pairs regrouped: %+v", groups)
	}
	if len(group.Candidates) != 3 || group.Candidates[0].ID != 2 {
		t.Fatal("cached candidates were mutated")
	}
}

func TestCleanupAnalysisHonorsDecisionSavedDuringMatching(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	mockFFProbe(t, root)
	full := clipFixtureVideo(t, root, "movie.mp4", "movie-content")
	clip := clipFixtureVideo(t, root, "excerpt.mp4", "clip")
	seedPerceptualHashRow(t, full, "ec24b8a3907f651d")
	seedPerceptualHashRow(t, clip, "ec24b8a3907f651d")
	// 近似重复刚读完哈希时，模拟另一审阅入口保存忽略决定。
	saved := false
	var saveErr error
	callback := "test:review-during-near-matching"
	if err := database.DB.Callback().Query().After("gorm:query").Register(callback, func(tx *gorm.DB) {
		if tx.Statement.Table == "video_perceptual_hashes" && !saved {
			saved = true
			saveErr = DismissNearDuplicateGroup([]uint{full.ID, clip.ID})
		}
	}); err != nil {
		t.Fatal(err)
	}
	defer database.DB.Callback().Query().Remove(callback)
	result, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil || saveErr != nil || !saved {
		t.Fatalf("analysis=%v decision=%v saved=%v", err, saveErr, saved)
	}
	if len(result.NearDuplicateGroups) != 0 {
		t.Fatalf("decision saved during analysis was ignored: %+v", result)
	}
}

func TestCleanupStatusHonorsPersistedReviewDecisions(t *testing.T) {
	for _, decision := range []string{"near", "same-source"} {
		t.Run(decision, func(t *testing.T) {
			setupCleanupServiceTestDB(t)
			root := t.TempDir()
			mockFFProbe(t, root)
			full := clipFixtureVideo(t, root, "movie.mp4", "movie-content")
			clip := clipFixtureVideo(t, root, "excerpt.mp4", "clip")
			seedPerceptualHashRow(t, full, "ec24b8a3907f651d")
			seedPerceptualHashRow(t, clip, "ec24b8a3907f651d")
			analysis, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
			if err != nil {
				t.Fatal(err)
			}
			if len(analysis.NearDuplicateGroups) != 1 {
				t.Fatalf("expected near candidate: %+v", analysis)
			}
			relation := models.VideoSameSourceRelation{VideoAID: full.ID, VideoBID: clip.ID, Status: models.VideoSameSourceStatusDetected, Confidence: "high", DetectionVersion: "test"}
			if err := database.DB.Create(&relation).Error; err != nil {
				t.Fatal(err)
			}
			analysis.SameSourceGroups = []CleanupSameSourceGroup{{RelationID: relation.ID, Preferred: full, Alternative: clip}}
			svc := &CleanupService{status: CleanupStatus{Completed: true, Analysis: analysis}}
			switch decision {
			case "near":
				err = DismissNearDuplicateGroup([]uint{full.ID, clip.ID})
			case "same-source":
				err = (&AISameSourceService{now: time.Now}).RejectRelation(relation.ID)
			}
			if err != nil {
				t.Fatal(err)
			}
			for i := 0; i < 2; i++ {
				status := svc.Status()
				if status.Error != "" || status.Analysis == nil {
					t.Fatalf("status error: %+v", status)
				}
				if len(status.Analysis.NearDuplicateGroups) != 0 || len(status.Analysis.SameSourceGroups) != 0 {
					t.Fatalf("rejected pair returned in another category: %+v", status)
				}
			}
			fresh, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
			if err != nil || len(fresh.NearDuplicateGroups) != 0 || len(fresh.SameSourceGroups) != 0 {
				t.Fatalf("reviewed pair returned after reanalysis: %+v err=%v", fresh, err)
			}
			if len(analysis.NearDuplicateGroups) != 1 || len(analysis.SameSourceGroups) != 1 {
				t.Fatal("reading status mutated shared analysis slices")
			}
		})
	}
}
