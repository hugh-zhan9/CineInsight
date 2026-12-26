package app

import (
	"context"
	"errors"
	"gorm.io/gorm"
	"testing"
	"time"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
	"video-master/services"
)

func reviewTestApp(t *testing.T) (*App, uint) {
	t.Helper()
	db := openAppLiveDatabase(t, func() *gorm.DB { return dbtest.OpenRaw(t) })
	tag := models.Tag{Name: "审阅标签", Color: "#778899"}
	video := models.Video{Name: "synthetic.mp4", Path: "/synthetic/review.mp4"}
	if err := db.Create(&tag).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	candidate := models.AITagCandidate{VideoID: video.ID, MatchedTagID: &tag.ID, SuggestedName: tag.Name, Confidence: "high", Status: "pending"}
	if err := db.Create(&candidate).Error; err != nil {
		t.Fatal(err)
	}
	a := &App{ctx: context.Background(), aiTaggingService: services.NewAITaggingService(), backgroundTasks: services.NewBackgroundTaskRegistry()}
	a.aiTaggingService.SetBackgroundTaskRegistry(a.backgroundTasks)
	t.Cleanup(a.stopAIReviewApprovals)
	return a, candidate.ID
}

func TestReviewAppMaintenanceGateAndTokenInvalidation(t *testing.T) {
	a, id := reviewTestApp(t)
	request := services.ReviewApprovalRequest{Scope: "loaded", IDs: []uint{id}}
	preview, err := a.PreviewAIReviewApproval("video", request)
	if err != nil {
		t.Fatal(err)
	}
	a.restoreMu.Lock()
	_, startErr := a.StartAIReviewApproval("video", preview.Token)
	_, previewErr := a.PreviewAIReviewApproval("video", request)
	a.restoreMu.Unlock()
	if !errors.Is(startErr, errDatabaseMaintenanceBusy) || !errors.Is(previewErr, errDatabaseMaintenanceBusy) {
		t.Fatalf("maintenance gate: %v %v", startErr, previewErr)
	}
	a.ctx = nil
	if err := a.enterDatabaseRestoreMode(false); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { a.releaseDatabaseRestoreMode(); a.releasePlaybackMaintenance() })
	if _, err := a.StartAIReviewApproval("video", preview.Token); err == nil {
		t.Fatal("maintenance admitted approval")
	}
	a.resumeAfterDatabaseRestoreFailure()
	if _, err := a.StartAIReviewApproval("video", preview.Token); !errors.Is(err, services.ErrReviewExpired) {
		t.Fatalf("old preview survived maintenance: %v", err)
	}
	fresh, err := a.PreviewAIReviewApproval("video", request)
	if err != nil || fresh.Token == preview.Token {
		t.Fatalf("fresh %+v %v", fresh, err)
	}
	if err := a.CancelAIReviewApproval("video", fresh.Token); err != nil {
		t.Fatal(err)
	}
	var candidate models.AITagCandidate
	if err := database.DB.First(&candidate, id).Error; err != nil || candidate.Status != "pending" {
		t.Fatalf("unexpected mutation %+v %v", candidate, err)
	}
	if _, err := a.GetAIReviewApproval("unknown", "", 0, 200); err == nil {
		t.Fatal("unknown kind accepted")
	}
}

func TestReviewAppCommittedResultDoesNotPolluteRegistry(t *testing.T) {
	a, id := reviewTestApp(t)
	preview, err := a.PreviewAIReviewApproval("video", services.ReviewApprovalRequest{Scope: "loaded", IDs: []uint{id}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := a.StartAIReviewApproval("video", preview.Token); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(3 * time.Second)
	var state services.ReviewApprovalState
	for time.Now().Before(deadline) {
		state, err = a.GetAIReviewApproval("video", preview.Token, 0, 200)
		if err != nil {
			t.Fatal(err)
		}
		if state.State != "running" {
			break
		}
		time.Sleep(time.Millisecond)
	}
	if state.State != "completed" || state.Succeeded != 1 || len(state.Results) != 1 {
		t.Fatalf("result %+v", state)
	}
	if running := a.backgroundTasks.Snapshot(); len(running) != 0 {
		t.Fatalf("review approval should not register a background task key: %v", running)
	}
}

func TestReviewAppQuitGuardChecksRunningDirectly(t *testing.T) {
	resetQuitGuardForTest(t)
	stubRuntimeEvents(t)
	a, id := reviewTestApp(t)
	if tasks := a.quitBlockingTasks(); len(tasks) != 0 {
		t.Fatalf("idle review approval should not block quit: %+v", tasks)
	}
	if a.beforeClose(nil) {
		t.Fatal("idle review approval blocked quit")
	}

	preview, err := a.PreviewAIReviewApproval("video", services.ReviewApprovalRequest{Scope: "loaded", IDs: []uint{id}})
	if err != nil {
		t.Fatal(err)
	}
	entered := make(chan struct{})
	release := make(chan struct{})
	var blocked bool
	const hookName = "test:pause_review_approval_for_quit_guard"
	if err := database.DB.Callback().Update().Before("gorm:update").Register(hookName, func(tx *gorm.DB) {
		if tx.Statement != nil && tx.Statement.Table == "ai_tag_candidates" && !blocked {
			blocked = true
			close(entered)
			<-release
		}
	}); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = database.DB.Callback().Update().Remove(hookName) })

	if _, err := a.StartAIReviewApproval("video", preview.Token); err != nil {
		t.Fatal(err)
	}
	select {
	case <-entered:
	case <-time.After(3 * time.Second):
		close(release)
		t.Fatal("review approval did not enter update")
	}
	if running := a.backgroundTasks.Snapshot(); len(running) != 0 {
		close(release)
		t.Fatalf("running review approval must not register background task key: %v", running)
	}
	tasks := a.quitBlockingTasks()
	if len(tasks) != 1 || tasks[0].Key != "ai_review" || tasks[0].Running != 1 {
		close(release)
		t.Fatalf("running review approval must block quit directly: %+v", tasks)
	}
	if !a.beforeClose(nil) {
		close(release)
		t.Fatal("beforeClose did not block running review approval")
	}
	close(release)
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if !a.aiTaggingService.ReviewApproval().IsRunning() {
			break
		}
		time.Sleep(time.Millisecond)
	}
	if tasks := a.quitBlockingTasks(); len(tasks) != 0 {
		t.Fatalf("completed review approval should no longer block quit: %+v", tasks)
	}
}
