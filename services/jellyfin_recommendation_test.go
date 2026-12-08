package services

import (
	"fmt"
	"net/http"
	"path/filepath"
	"slices"
	"testing"
	"video-master/database"
	"video-master/models"
)

const fileballRecommendationPath = "/Users/" + jellyfinUserID + "/Items?EnableImages=false&EnableTotalRecordCount=false&ImageTypeLimit=0&IncludeItemTypes=Movie,Series,MusicArtist&Limit=3&Recursive=true&SortBy=IsFavoriteOrLiked,Random"

func fileballRecommendationIDs(t *testing.T, s *JellyfinServer, token, filters string, wantTotal int) []string {
	t.Helper()
	items, total := jellyfinItems(t, jellyfinRequest(s, "GET", fileballRecommendationPath+filters, token, ""))
	if total != wantTotal || len(items) != min(3, wantTotal) {
		t.Fatalf("got %d recommendations out of %d, want %d out of %d", len(items), total, min(3, wantTotal), wantTotal)
	}
	ids := make([]string, 0, len(items))
	for _, item := range items {
		id := item["Id"].(string)
		if slices.Contains(ids, id) {
			t.Fatalf("duplicate recommendation %s in one batch", id)
		}
		ids = append(ids, id)
	}
	return ids
}

func addFileballRecommendationVideo(t *testing.T, dir, name string) models.Video {
	t.Helper()
	video := models.Video{Name: name, Directory: dir, Path: filepath.Join(dir, name)}
	mustCreateFile(t, video.Path)
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	return video
}

func TestJellyfinFileballRecommendationsWithoutReplacement(t *testing.T) {
	s, token, first, second := jellyfinLibraryFixture(t)
	unseen := map[string]bool{jellyfinID(jellyVideo, first.ID): true, jellyfinID(jellyVideo, second.ID): true}
	for i := range 5 {
		video := addFileballRecommendationVideo(t, first.Directory, fmt.Sprintf("candidate-%d.mp4", i))
		unseen[jellyfinID(jellyVideo, video.ID)] = true
	}
	firstBatch := fileballRecommendationIDs(t, s, token, "", 7)
	s.Stop()
	s = jellyfinTestServer(t)
	secondBatch := fileballRecommendationIDs(t, s, token, "", 7)
	for _, id := range append(firstBatch, secondBatch...) {
		if !unseen[id] {
			t.Fatalf("video %s was repeated before the initial round ended, including across restart", id)
		}
		delete(unseen, id)
	}

	refill := fileballRecommendationIDs(t, s, token, "", 7)
	if !unseen[refill[0]] {
		t.Fatalf("last unseen video %v should come before refill: %v", unseen, refill)
	}
	for _, id := range fileballRecommendationIDs(t, s, token, "", 7) {
		if slices.Contains(refill, id) {
			t.Fatalf("video %s from the refill batch was immediately repeated", id)
		}
	}
}

func TestJellyfinFileballRecommendationsExhaustionAndVisibility(t *testing.T) {
	s, token, first, second := jellyfinLibraryFixture(t)
	root := first.Directory
	private := filepath.Join(root, "private")
	addFileballRecommendationVideo(t, private, "blacklisted.mp4")
	if err := database.DB.Model(&models.Settings{}).Where("1 = 1").Update("scan_exclude_paths", private).Error; err != nil {
		t.Fatal(err)
	}
	hidden := addFileballRecommendationVideo(t, root, "hidden.mp4")
	if err := database.DB.Delete(&hidden).Error; err != nil {
		t.Fatal(err)
	}
	stale := addFileballRecommendationVideo(t, root, "stale.mp4")
	if err := database.DB.Model(&stale).Update("is_stale", true).Error; err != nil {
		t.Fatal(err)
	}
	if w := jellyfinRequest(s, "GET", fileballRecommendationPath+"&SortOrder=Sideways", token, ""); w.Code != http.StatusBadRequest {
		t.Fatalf("invalid random SortOrder returned %d", w.Code)
	}

	want := []string{jellyfinID(jellyVideo, first.ID), jellyfinID(jellyVideo, second.ID)}
	slices.Sort(want)
	for range 2 {
		got := fileballRecommendationIDs(t, s, token, "", 2)
		slices.Sort(got)
		if !slices.Equal(got, want) {
			t.Fatalf("visible recommendations = %v, want %v", got, want)
		}
	}
	added := addFileballRecommendationVideo(t, root, "new.mp4")
	got := fileballRecommendationIDs(t, s, token, "", 3)
	if got[0] != jellyfinID(jellyVideo, added.ID) {
		t.Fatalf("newly added video should come before previously seen videos: %v", got)
	}
}

func TestJellyfinFileballRecommendationsResetOnlyRequestedScope(t *testing.T) {
	s, token, tagged, outside := jellyfinLibraryFixture(t)
	tag := models.Tag{Name: "narrow"}
	if err := database.DB.Model(&tagged).Association("Tags").Append(&tag); err != nil {
		t.Fatal(err)
	}
	fileballRecommendationIDs(t, s, token, "", 2)
	got := fileballRecommendationIDs(t, s, token, "&ParentId="+jellyfinID(jellyTag, tag.ID), 1)
	if got[0] != jellyfinID(jellyVideo, tagged.ID) {
		t.Fatalf("recommendation left the requested tag scope: %v", got)
	}
	var history models.JellyfinRecommendationHistory
	if err := database.DB.Where("video_id = ?", outside.ID).First(&history).Error; err != nil {
		t.Fatalf("resetting the tag scope lost history for video %d outside it: %v", outside.ID, err)
	}
}

func fileballRecommendationIDsWithLimit(t *testing.T, s *JellyfinServer, token string, limit int, filters string, wantTotal int) []string {
	t.Helper()
	path := fmt.Sprintf("/Users/%s/Items?EnableImages=false&EnableTotalRecordCount=false&ImageTypeLimit=0&IncludeItemTypes=Movie,Series,MusicArtist&Limit=%d&Recursive=true&SortBy=IsFavoriteOrLiked,Random%s", jellyfinUserID, limit, filters)
	items, total := jellyfinItems(t, jellyfinRequest(s, "GET", path, token, ""))
	if total != wantTotal || len(items) != min(limit, wantTotal) {
		t.Fatalf("got %d recommendations out of %d, want %d out of %d", len(items), total, min(limit, wantTotal), wantTotal)
	}
	ids := make([]string, 0, len(items))
	for _, item := range items {
		id := item["Id"].(string)
		if slices.Contains(ids, id) {
			t.Fatalf("duplicate recommendation %s in one batch", id)
		}
		ids = append(ids, id)
	}
	return ids
}

func TestJellyfinRecommendationsPreferUnwatchedAcrossRoundReset(t *testing.T) {
	s, token, u1, u2 := jellyfinLibraryFixture(t)
	root := u1.Directory
	u3 := addFileballRecommendationVideo(t, root, "unwatched-3.mp4")
	u4 := addFileballRecommendationVideo(t, root, "unwatched-4.mp4")
	w1 := addFileballRecommendationVideo(t, root, "watched-1.mp4")
	w2 := addFileballRecommendationVideo(t, root, "watched-2.mp4")
	r1 := addFileballRecommendationVideo(t, root, "resumable-1.mp4")
	r2 := addFileballRecommendationVideo(t, root, "resumable-2.mp4")
	for _, id := range []uint{w1.ID, w2.ID} {
		if err := database.DB.Model(&models.Video{}).Where("id = ?", id).Update("is_watched", true).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, id := range []uint{r1.ID, r2.ID} {
		if err := database.DB.Model(&models.Video{}).Where("id = ?", id).Update("watch_position_seconds", 30).Error; err != nil {
			t.Fatal(err)
		}
	}

	unwatchedSet := map[string]bool{
		jellyfinID(jellyVideo, u1.ID): true,
		jellyfinID(jellyVideo, u2.ID): true,
		jellyfinID(jellyVideo, u3.ID): true,
		jellyfinID(jellyVideo, u4.ID): true,
	}

	batch1 := fileballRecommendationIDs(t, s, token, "", 8)
	remaining := map[string]bool{}
	for id := range unwatchedSet {
		remaining[id] = true
	}
	for _, id := range batch1 {
		if !unwatchedSet[id] {
			t.Fatalf("batch1 mixed non-unwatched video %s: %v", id, batch1)
		}
		delete(remaining, id)
	}

	// Only 1 unseen unwatched video remains; round reset must refill from unwatched only, never watched/resumable.
	batch2 := fileballRecommendationIDs(t, s, token, "", 8)
	for _, id := range batch2 {
		if !unwatchedSet[id] {
			t.Fatalf("batch2 mixed non-unwatched video %s on round reset: %v", id, batch2)
		}
	}
	if !remaining[batch2[0]] {
		t.Fatalf("last unseen unwatched %v should come first in batch2: %v", remaining, batch2)
	}

	// Next batch must still draw only from unwatched and start with the 1 unwatched video absent from batch2.
	batch3 := fileballRecommendationIDs(t, s, token, "", 8)
	for _, id := range batch3 {
		if !unwatchedSet[id] {
			t.Fatalf("batch3 mixed non-unwatched video %s: %v", id, batch3)
		}
	}
	if slices.Contains(batch2, batch3[0]) {
		t.Fatalf("batch3[0]=%s repeated batch2=%v before remaining unwatched video", batch3[0], batch2)
	}
}

func TestJellyfinRecommendationsBackfillFromNonUnwatchedWhenShort(t *testing.T) {
	s, token, u1, u2 := jellyfinLibraryFixture(t)
	root := u1.Directory
	w1 := addFileballRecommendationVideo(t, root, "watched-1.mp4")
	w2 := addFileballRecommendationVideo(t, root, "watched-2.mp4")
	r1 := addFileballRecommendationVideo(t, root, "resumable-1.mp4")
	r2 := addFileballRecommendationVideo(t, root, "resumable-2.mp4")
	r3 := addFileballRecommendationVideo(t, root, "resumable-3.mp4")
	for _, id := range []uint{w1.ID, w2.ID} {
		if err := database.DB.Model(&models.Video{}).Where("id = ?", id).Update("is_watched", true).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, id := range []uint{r1.ID, r2.ID, r3.ID} {
		if err := database.DB.Model(&models.Video{}).Where("id = ?", id).Update("watch_position_seconds", 40).Error; err != nil {
			t.Fatal(err)
		}
	}

	unwatchedSet := map[string]bool{
		jellyfinID(jellyVideo, u1.ID): true,
		jellyfinID(jellyVideo, u2.ID): true,
	}
	fallbackSet := map[string]bool{
		jellyfinID(jellyVideo, w1.ID): true,
		jellyfinID(jellyVideo, w2.ID): true,
		jellyfinID(jellyVideo, r1.ID): true,
		jellyfinID(jellyVideo, r2.ID): true,
		jellyfinID(jellyVideo, r3.ID): true,
	}

	batch1 := fileballRecommendationIDsWithLimit(t, s, token, 5, "", 7)
	for _, id := range batch1[:2] {
		if !unwatchedSet[id] {
			t.Fatalf("batch1[:2] should be the 2 unwatched videos, got %v", batch1)
		}
	}
	unseenFallback := map[string]bool{}
	for id := range fallbackSet {
		unseenFallback[id] = true
	}
	for _, id := range batch1[2:] {
		if !fallbackSet[id] {
			t.Fatalf("batch1[2:] should backfill from watched/resumable, got %v", batch1)
		}
		delete(unseenFallback, id)
	}

	// Second request: unwatched pool resets to keep the 2 unwatched first; fallback consumes the 2 remaining unseen first.
	batch2 := fileballRecommendationIDsWithLimit(t, s, token, 5, "", 7)
	for _, id := range batch2[:2] {
		if !unwatchedSet[id] {
			t.Fatalf("batch2[:2] should keep the 2 unwatched videos first, got %v", batch2)
		}
	}
	for _, id := range batch2[2:4] {
		if !unseenFallback[id] {
			t.Fatalf("batch2[2:4] should consume remaining unseen fallback %v before refill, got %v", unseenFallback, batch2)
		}
	}
	if !fallbackSet[batch2[4]] {
		t.Fatalf("batch2[4] should refill from fallback pool, got %v", batch2)
	}

	// Third request: unwatched stay first, and fallback continues without immediately repeating batch2's fallback items.
	batch3 := fileballRecommendationIDsWithLimit(t, s, token, 5, "", 7)
	for _, id := range batch3[:2] {
		if !unwatchedSet[id] {
			t.Fatalf("batch3[:2] should keep the 2 unwatched videos first, got %v", batch3)
		}
	}
	for _, id := range batch3[2:4] {
		if !fallbackSet[id] || slices.Contains(batch2[2:], id) {
			t.Fatalf("batch3[2:4] repeated batch2 fallback %v before unseen fallback items: %v", batch2[2:], batch3)
		}
	}
}

func TestJellyfinRecommendationsFallbackWhenNoUnwatched(t *testing.T) {
	s, token, first, second := jellyfinLibraryFixture(t)
	root := first.Directory
	third := addFileballRecommendationVideo(t, root, "third.mp4")
	fourth := addFileballRecommendationVideo(t, root, "fourth.mp4")
	for _, id := range []uint{first.ID, second.ID} {
		if err := database.DB.Model(&models.Video{}).Where("id = ?", id).Update("is_watched", true).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, id := range []uint{third.ID, fourth.ID} {
		if err := database.DB.Model(&models.Video{}).Where("id = ?", id).Update("watch_position_seconds", 25).Error; err != nil {
			t.Fatal(err)
		}
	}

	all := map[string]bool{
		jellyfinID(jellyVideo, first.ID):  true,
		jellyfinID(jellyVideo, second.ID): true,
		jellyfinID(jellyVideo, third.ID):  true,
		jellyfinID(jellyVideo, fourth.ID): true,
	}
	batch1 := fileballRecommendationIDs(t, s, token, "", 4)
	for _, id := range batch1 {
		delete(all, id)
	}
	batch2 := fileballRecommendationIDs(t, s, token, "", 4)
	if !all[batch2[0]] {
		t.Fatalf("remaining unseen non-unwatched %v should come first in batch2: %v", all, batch2)
	}

	// Explicit IsPlayed=true or IsResumable=true still works even after unwatched videos are added.
	addFileballRecommendationVideo(t, root, "fresh-unwatched.mp4")
	played := fileballRecommendationIDsWithLimit(t, s, token, 2, "&IsPlayed=true", 2)
	wantPlayed := []string{jellyfinID(jellyVideo, first.ID), jellyfinID(jellyVideo, second.ID)}
	slices.Sort(played)
	slices.Sort(wantPlayed)
	if !slices.Equal(played, wantPlayed) {
		t.Fatalf("IsPlayed=true recommendations = %v, want %v", played, wantPlayed)
	}

	resumable := fileballRecommendationIDsWithLimit(t, s, token, 2, "&IsResumable=true", 2)
	wantResumable := []string{jellyfinID(jellyVideo, third.ID), jellyfinID(jellyVideo, fourth.ID)}
	slices.Sort(resumable)
	slices.Sort(wantResumable)
	if !slices.Equal(resumable, wantResumable) {
		t.Fatalf("IsResumable=true recommendations = %v, want %v", resumable, wantResumable)
	}
}
