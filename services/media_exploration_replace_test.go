package services

import (
	"context"
	"fmt"
	"reflect"
	"testing"
	"video-master/database"
	"video-master/models"
)

func TestMediaExplorationReplaceKeepsSlotsAndReceipt(t *testing.T) {
	s, state := explorationFixture(t, 1030)
	before := append([]ExplorationSceneEntry(nil), state.Entries...)
	req := explorationRequest(state, "replace")
	req.EntryIDs = []uint{before[0].EntryID}
	next := explorationUpdate(t, s, req)
	if next.SceneID != state.SceneID || next.Entries[0].EntryID == before[0].EntryID || next.Entries[0].Slot != 0 || !reflect.DeepEqual(next.Entries[1:], before[1:]) {
		t.Fatal("replacement moved the wall")
	}
	again := explorationUpdate(t, s, req)
	if !reflect.DeepEqual(next, again) {
		t.Fatal("replayed replacement changed result")
	}
	if _, err := s.Items(context.Background(), ExplorationItemsRequest{ExplorationContext: next.ExplorationContext, EntryIDs: req.EntryIDs}); err == nil {
		t.Fatal("retired entry remains addressable")
	}
}

func TestMediaExplorationReplaceAutomaticallyStartsRoundOutsideWall(t *testing.T) {
	s, state := explorationFixture(t, 1026)
	ids := []uint{}
	for _, e := range state.Entries {
		ids = append(ids, e.EntryID)
	}
	state = explorationPresent(t, s, state, ids)
	for i := 0; i < 3; i++ {
		oldRound := state.RoundID
		excluded := map[uint]bool{}
		for _, e := range state.Entries {
			excluded[e.MediaID] = true
		}
		req := explorationRequest(state, "replace")
		req.EntryIDs = []uint{state.Entries[0].EntryID}
		next := explorationUpdate(t, s, req)
		if excluded[next.Entries[0].MediaID] {
			t.Fatal("replacement repeats an item on the wall")
		}
		if i == 2 && next.RoundID == oldRound {
			t.Fatal("exhausted pool did not start another round")
		}
		state = next
	}
}

func TestMediaExplorationReplenishDeletedAndSmallPool(t *testing.T) {
	s, state := explorationFixture(t, 1025)
	deleted := state.Entries[4]
	if err := database.DB.Delete(&models.Image{}, deleted.MediaID).Error; err != nil {
		t.Fatal(err)
	}
	next := explorationUpdate(t, s, explorationRequest(state, "replenish"))
	if next.Entries[4].MediaID == deleted.MediaID || next.Entries[4].Slot != 4 {
		t.Fatal("deleted slot not replenished")
	}
	req := explorationRequest(next, "replace")
	req.EntryIDs = []uint{next.Entries[0].EntryID}
	unchanged := explorationUpdate(t, s, req)
	if !reflect.DeepEqual(next.Entries, unchanged.Entries) || next.RoundID != unchanged.RoundID {
		t.Fatal("no alternative must keep existing wall without cycling")
	}
}

func TestMediaExplorationReplacePrioritizesUnwatchedDynamically(t *testing.T) {
	setupVideoServiceTestDB(t)
	rows := make([]models.Video, explorationSceneLimit+3)
	for i := range rows {
		rows[i] = models.Video{
			Name:      fmt.Sprintf("r-%d.mp4", i),
			Path:      fmt.Sprintf("/replace/r-%d.mp4", i),
			Directory: "/replace",
			Duration:  120,
		}
	}
	if err := database.DB.CreateInBatches(&rows, 100).Error; err != nil {
		t.Fatal(err)
	}
	s := NewMediaExplorationService()
	state, err := s.Open(context.Background(), "video")
	if err != nil {
		t.Fatal(err)
	}
	var waiting []models.MediaExplorationEntry
	if err := database.DB.Where("scene_id = ?", "").Order("order_position, id").Find(&waiting).Error; err != nil {
		t.Fatal(err)
	}
	if len(waiting) != 3 {
		t.Fatalf("expected 3 waiting entries, got %d", len(waiting))
	}
	// 队首两条中途分别变为已看和继续观看，仅第 3 条保持未看。
	if err := database.DB.Model(&models.Video{}).Where("id = ?", waiting[0].MediaID).Update("is_watched", true).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&models.Video{}).Where("id = ?", waiting[1].MediaID).Update("watch_position_seconds", 18).Error; err != nil {
		t.Fatal(err)
	}
	req := explorationRequest(state, "replace")
	req.EntryIDs = []uint{state.Entries[0].EntryID}
	next := explorationUpdate(t, s, req)
	if next.Entries[0].MediaID != waiting[2].MediaID {
		t.Fatalf("replace should pick remaining unwatched video %d ahead of watched/resumable, got %d", waiting[2].MediaID, next.Entries[0].MediaID)
	}

	// 再补位时已无未看候补，应回退到已看/继续观看。
	req2 := explorationRequest(next, "replace")
	req2.EntryIDs = []uint{next.Entries[1].EntryID}
	fallback := explorationUpdate(t, s, req2)
	if fallback.Entries[1].MediaID != waiting[0].MediaID && fallback.Entries[1].MediaID != waiting[1].MediaID {
		t.Fatalf("replace should fall back to watched/resumable when unwatched exhausted, got %d", fallback.Entries[1].MediaID)
	}
}
