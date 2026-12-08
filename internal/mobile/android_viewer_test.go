package mobile

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func androidFixture(t *testing.T) (*ShortFeedHTTPServer, string, models.Video) {
	t.Helper()
	_, _, server := newShortFeedAccessFixture(t)
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	root := filepath.Join(dir, "media")
	mustCreateFile(t, filepath.Join(root, "LanTest.mp4"))
	token := strings.Repeat("b", 64)
	if err = os.WriteFile(filepath.Join(dir, "android-viewer.key"), []byte(token), 0600); err != nil {
		t.Fatal(err)
	}
	photo := filepath.Join(root, "LanPhoto.png")
	file, err := os.Create(photo)
	if err != nil {
		t.Fatal(err)
	}
	canvas := image.NewRGBA(image.Rect(0, 0, 64, 48))
	for y := 0; y < 48; y++ {
		for x := 0; x < 64; x++ {
			canvas.Set(x, y, color.RGBA{R: uint8(x * 3), G: 136, B: uint8(y * 5), A: 255})
		}
	}
	if err = png.Encode(file, canvas); err != nil {
		t.Fatal(err)
	}
	file.Close()
	video := models.Video{Name: "LanTest.mp4", Path: filepath.Join(root, "LanTest.mp4"), Directory: root, Duration: 24, Size: 1}
	img := models.Image{Name: "LanPhoto.png", Path: photo, Directory: root, Format: "png", Width: 64, Height: 48}
	actor := models.Person{DisplayName: "LanArtist"}
	group := models.MediaCollection{Name: "LanSeries", NormalizedName: "lanseries"}
	for _, row := range []any{&models.ScanDirectory{Path: root}, &models.ImageDirectory{Path: root}, &video, &img, &actor, &group} {
		if err = database.DB.Create(row).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, row := range []any{&models.VideoPerson{PersonID: actor.ID, VideoID: video.ID}, &models.ImagePerson{PersonID: actor.ID, ImageID: img.ID}, &models.CollectionVideo{CollectionID: group.ID, VideoID: video.ID, Position: 1}, &models.WatchlistEntry{Title: "LanWish", Kind: "movie"}} {
		if err = database.DB.Create(row).Error; err != nil {
			t.Fatal(err)
		}
	}
	server.ConfigureAndroidViewer(dir, services.NewThumbnailService(server.feed.videoService, dir), services.NewImageThumbnailService(dir))
	return server, token, video
}

func TestAndroidViewerTabsAndBoundaries(t *testing.T) {
	server, key, video := androidFixture(t)
	handler := server.Handler()
	call := func(method, route, body, token string, secure bool, headers ...string) *httptest.ResponseRecorder {
		req := shortFeedRequest(method, "/short-api/android/v1/"+route, body, "127.0.0.1:5000")
		if secure {
			req.TLS = &tls.ConnectionState{}
		}
		req.Header.Set("X-CineInsight-Viewer", token)
		for index := 0; index < len(headers); index += 2 {
			req.Header.Set(headers[index], headers[index+1])
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}
	for _, tab := range []string{"home", "discover", "explore", "videos", "people", "collections", "images", "lists", "recap"} {
		t.Run(tab, func(t *testing.T) {
			out := call("GET", "browse?tab="+tab, "", key, true)
			var page androidPage
			if out.Code != 200 || json.Unmarshal(out.Body.Bytes(), &page) != nil || len(page.Items) == 0 || strings.Contains(out.Body.String(), video.Directory) {
				t.Fatalf("%d %s", out.Code, out.Body.String())
			}
		})
	}
	bad := call("GET", "browse?tab=images", "", "", true)
	if bad.Code != 403 {
		t.Fatal(bad.Code)
	}
	if out := call("GET", "browse?tab=images", "", key, false); out.Code != 403 {
		t.Fatal(out.Code)
	}
	media := fmt.Sprintf("media/video/%d", video.ID)
	head := call("HEAD", media, "", key, true)
	tag := head.Header().Get("ETag")
	if len(tag) != 66 || head.Code != 200 || head.Body.Len() != 0 || head.Header().Get("Cache-Control") != "private, max-age=60" {
		t.Fatal("invalid media HEAD", head.Code, tag)
	}
	part := call("GET", media, "", key, true, "Range", "bytes=0-0", "If-Match", tag)
	if part.Code != 206 || part.Header().Get("Content-Range") != "bytes 0-0/1" || part.Body.String() != "x" {
		t.Fatal("bad range", part.Code)
	}
	if part := call("GET", media, "", key, true, "Range", "bytes=0-0", "If-Match", `"stale"`); part.Code != 412 {
		t.Fatal(part.Code)
	}
	subtitle := fmt.Sprintf("subtitle/video/%d?version=", video.ID)
	current := subtitle + strings.Trim(tag, `"`)
	if reply := call("GET", current, "", key, true); reply.Code != 200 || !strings.Contains(reply.Body.String(), `"absent"`) {
		t.Fatal(reply.Body.String())
	}
	if err := os.WriteFile(strings.TrimSuffix(video.Path, ".mp4")+".srt", []byte("1\n00:00:00,300 --> 00:00:06,200\n局域网\nLocal network\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if reply := call("GET", current, "", key, true); reply.Code != 200 || !strings.Contains(reply.Body.String(), `局域网\nLocal network`) || !strings.Contains(reply.Body.String(), `"start_ms":300`) || strings.Contains(reply.Body.String(), video.Directory) {
		t.Fatal(reply.Body.String())
	}
	if reply := call("GET", subtitle+strings.Repeat("0", 64), "", key, true); reply.Code != 412 {
		t.Fatal(reply.Code)
	}
	if err := server.feed.SetShortFeedPIN("246800"); err != nil {
		t.Fatal(err)
	}
	if reply := call("GET", current, "", key, true); reply.Code != 401 {
		t.Fatal(reply.Code)
	}
	if err := server.feed.ClearShortFeedPIN(); err != nil {
		t.Fatal(err)
	}
	out := call("POST", fmt.Sprintf("item/video/%d/favorite", video.ID), `{"favorite":true}`, key, true)
	if out.Code != 200 {
		t.Fatal(out.Body.String())
	}
	out = call("GET", "browse?tab=videos&filter=favorite", "", key, true)
	if !strings.Contains(out.Body.String(), "LanTest.mp4") {
		t.Fatal(out.Body.String())
	}
	if err := database.DB.Model(&video).Update("is_stale", true).Error; err != nil {
		t.Fatal(err)
	}
	out = call("GET", fmt.Sprintf("media/video/%d", video.ID), "", key, true)
	if out.Code != 404 {
		t.Fatal(out.Code)
	}
	if reply := call("GET", current, "", key, true); reply.Code != 404 {
		t.Fatal(reply.Code)
	}
	out = call("POST", fmt.Sprintf("item/video/%d/favorite", video.ID), `{"favorite":false}`, key, true)
	if out.Code != 404 {
		t.Fatal(out.Code)
	}
}

func TestAndroidViewerAssetCachingAndLargeRange(t *testing.T) {
	server, key, video := androidFixture(t)
	handler := server.Handler()
	get := func(route, header, value string) *httptest.ResponseRecorder {
		req := shortFeedRequest(http.MethodGet, "/short-api/android/v1/"+route, "", "127.0.0.1:5000")
		req.TLS = &tls.ConnectionState{}
		req.Header.Set("X-CineInsight-Viewer", key)
		if header != "" {
			req.Header.Set(header, value)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}
	var photo models.Image
	if err := database.DB.First(&photo).Error; err != nil {
		t.Fatal(err)
	}
	for _, kind := range []string{"thumb", "media"} {
		t.Run(kind, func(t *testing.T) {
			route := fmt.Sprintf("%s/image/%d", kind, photo.ID)
			res := get(route, "", "")
			tag := res.Header().Get("ETag")
			if res.Code != http.StatusOK || res.Body.Len() == 0 || len(tag) < 3 || res.Header().Get("Cache-Control") != "private, max-age=300" {
				t.Fatalf("invalid asset response: status=%d bytes=%d headers=%v", res.Code, res.Body.Len(), res.Header())
			}
			cached := get(route, "If-None-Match", tag)
			if cached.Code != http.StatusNotModified || cached.Body.Len() != 0 || cached.Header().Get("ETag") != tag || cached.Header().Get("Cache-Control") != "private, max-age=300" {
				t.Fatalf("conditional response: status=%d bytes=%d headers=%v", cached.Code, cached.Body.Len(), cached.Header())
			}
		})
	}
	data := make([]byte, 768<<10)
	for i := range data {
		data[i] = byte(i*37 + (i>>8)*11 + (i>>16)*19)
	}
	if err := os.WriteFile(video.Path, data, 0600); err != nil {
		t.Fatal(err)
	}
	const start, end = 12345, 373456
	res := get(fmt.Sprintf("media/video/%d", video.ID), "Range", fmt.Sprintf("bytes=%d-%d", start, end))
	if res.Code != http.StatusPartialContent || res.Header().Get("Content-Range") != fmt.Sprintf("bytes %d-%d/%d", start, end, len(data)) || !bytes.Equal(res.Body.Bytes(), data[start:end+1]) {
		t.Fatalf("large Range response: status=%d bytes=%d headers=%v", res.Code, res.Body.Len(), res.Header())
	}
}

func TestAndroidViewerHandsetFixture(t *testing.T) {
	identity := os.Getenv("CINEINSIGHT_HANDSET_TEST_IDENTITY")
	if identity == "" {
		t.Skip("explicit handset verification only")
	}
	server, _, video := androidFixture(t)
	server.viewer.keyFile = filepath.Join(identity, "android-viewer.key")
	server.config.BindAddress = "0.0.0.0"
	server.config.PortStart = 18108
	server.config.PortEnd = 18108
	if sample := os.Getenv("CINEINSIGHT_HANDSET_TEST_MP4"); sample != "" {
		in, err := os.Open(sample)
		if err != nil {
			t.Fatal(err)
		}
		defer in.Close()
		out, err := os.Create(video.Path)
		if err != nil {
			t.Fatal(err)
		}
		_, err = io.Copy(out, in)
		closeErr := out.Close()
		if err != nil || closeErr != nil {
			t.Fatal(err, closeErr)
		}
	} else if output, err := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=15", "-t", "24", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-movflags", "+faststart", video.Path).CombinedOutput(); err != nil {
		t.Fatalf("fixture video: %v %s", err, output)
	}
	probe, err := exec.Command("ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", video.Path).Output()
	if err != nil {
		t.Fatal(err)
	}
	duration, err := strconv.ParseFloat(strings.TrimSpace(string(probe)), 64)
	if err != nil || duration <= 0 {
		t.Fatalf("invalid fixture duration: %q", probe)
	}
	info, err := os.Stat(video.Path)
	if err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&video).Updates(map[string]any{"duration": duration, "size": info.Size()}).Error; err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(strings.TrimSuffix(video.Path, ".mp4")+".srt", []byte("1\n00:00:00,300 --> 00:00:18,000\n局域网字幕验证\nLAN subtitle check\n\n2\n00:00:18,000 --> 00:00:44,000\n第二段 · 时间同步\nSecond cue\n\n3\n00:00:44,000 --> 00:02:30,000\n跳转后字幕\nSeek verified\n"), 0600); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	server.mu.Lock()
	server.startAndroidTLSOnPortLocked("18444")
	secure := server.androidServer
	server.mu.Unlock()
	if secure == nil {
		t.Fatal("fixture TLS port unavailable")
	}
	defer secure.Close()
	t.Log("Handset fixture ready; only the synthetic library is shared")
	deadline := time.NewTimer(12 * time.Minute)
	defer deadline.Stop()
	finish := os.Getenv("CINEINSIGHT_HANDSET_TEST_DONE")
	for {
		select {
		case <-ctx.Done():
			return
		case <-deadline.C:
			return
		case <-time.After(time.Second):
			if _, err := os.Stat(finish); finish != "" && err == nil {
				return
			}
		}
	}
}

func TestAndroidLibraryPagesDetailsAndTrash(t *testing.T) {
	server, key, video := androidFixture(t)
	for index := 0; index < 42; index++ {
		name := fmt.Sprintf("Fixture-%d.mp4", index)
		row := models.Video{Name: name, Directory: video.Directory, Path: filepath.Join(video.Directory, name), Duration: 120}
		if err := database.DB.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, filter := range []string{"", "recent"} {
		first, err := server.androidBrowse(context.Background(), "home", filter, "", 0, 0)
		if err != nil || !first.More || len(first.Items) != androidPageSize {
			t.Fatalf("first %s: %v", filter, err)
		}
		second, err := server.androidBrowse(context.Background(), "home", filter, "", 0, len(first.Items))
		if err != nil || second.More || len(second.Items) == 0 {
			t.Fatalf("next %s: %v", filter, err)
		}
		seen := map[uint]bool{}
		for _, card := range append(first.Items, second.Items...) {
			if seen[card.ID] {
				t.Fatal("duplicate row")
			}
			seen[card.ID] = true
		}
	}
	for _, filter := range []string{"progress", "watchlist", "month", "tonight", "resume"} {
		if _, err := server.androidBrowse(context.Background(), "home", filter, "", 0, 0); err != nil {
			t.Fatalf("%s: %v", filter, err)
		}
	}
	call := func(method, route, body, token string) *httptest.ResponseRecorder {
		req := shortFeedRequest(method, "/short-api/android/v1/"+route, body, "127.0.0.1:5000")
		req.TLS = &tls.ConnectionState{}
		req.Header.Set("X-CineInsight-Viewer", token)
		rec := httptest.NewRecorder()
		server.Handler().ServeHTTP(rec, req)
		return rec
	}
	detail := fmt.Sprintf("details/video/%d", video.ID)
	remove := fmt.Sprintf("item/video/%d/trash", video.ID)
	out := call("GET", detail, "", key)
	var info struct {
		Title, Version      string
		People, Collections []androidNamed
	}
	if out.Code != 200 || json.Unmarshal(out.Body.Bytes(), &info) != nil || info.Title != video.Name || len(info.People) != 1 || len(info.Collections) != 1 || len(info.Version) != 64 || strings.Contains(out.Body.String(), video.Path) {
		t.Fatal("invalid detail projection")
	}
	group := models.VideoVersionGroup{Title: "Fixture versions", Revision: 1}
	if err := database.DB.Create(&group).Error; err != nil {
		t.Fatal(err)
	}
	var alternate models.Video
	if err := database.DB.Where("name=?", "Fixture-1.mp4").First(&alternate).Error; err != nil {
		t.Fatal(err)
	}
	for index, id := range []uint{video.ID, alternate.ID} {
		if err := database.DB.Create(&models.VideoVersionMember{VideoID: id, GroupID: group.ID, Position: index + 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	var links struct {
		Versions []androidCard
		Related  []androidCard
	}
	out = call("GET", detail, "", key)
	if err := json.Unmarshal(out.Body.Bytes(), &links); err != nil || len(links.Versions) != 1 || links.Versions[0].ID != alternate.ID || len(links.Related) == 0 || strings.Contains(out.Body.String(), video.Directory) {
		t.Fatal("scoped related and version projections")
	}
	prefix := fmt.Sprintf("item/video/%d/", video.ID)
	if call("POST", prefix+"metadata", `{"field":"description","before":"","value":"Fixture note"}`, key).Code != 200 || call("POST", prefix+"metadata", `{"field":"description","before":"","value":"stale"}`, key).Code != 409 || call("POST", prefix+"metadata", `{"field":"path","before":"","value":"unsafe"}`, key).Code != 400 {
		t.Fatal("field update failed to enforce field and revision boundaries")
	}
	if call("POST", prefix+"tag", `{"name":"FixtureTag","attached":true}`, key).Code != 200 {
		t.Fatal("create and attach tag")
	}
	var choices struct{ Items []androidNamed }
	out = call("GET", detail+"?tag_search=FixtureTag", "", key)
	if out.Code != 200 || json.Unmarshal(out.Body.Bytes(), &choices) != nil || len(choices.Items) != 1 {
		t.Fatal("search tags")
	}
	tagID := choices.Items[0].ID
	filtered, err := server.androidBrowse(context.Background(), "videos", "tag", "", tagID, 0)
	if err != nil || len(filtered.Items) != 1 || filtered.Items[0].ID != video.ID {
		t.Fatal("tag browse")
	}
	if call("POST", prefix+"tag", fmt.Sprintf(`{"tag_id":%d,"attached":false}`, tagID), key).Code != 200 {
		t.Fatal("detach tag")
	}
	if call("POST", prefix+"rating", `{"rating":9.5}`, key).Code != 200 || call("POST", prefix+"rating", `{"rating":9.7}`, key).Code != 400 || call("POST", prefix+"watched", `{"watched":true}`, key).Code != 200 {
		t.Fatal("watch or rating")
	}
	if call("POST", prefix+"bookmark", `{"start_ms":2000,"title":"Cue","version":"`+info.Version+`"}`, key).Code != 200 {
		t.Fatal("bookmark creation")
	}
	out = call("GET", detail, "", key)
	if !strings.Contains(out.Body.String(), `"rating":9.5`) || !strings.Contains(out.Body.String(), `"watched":true`) || !strings.Contains(out.Body.String(), `"title":"Cue"`) {
		t.Fatal("detail did not reflect updates")
	}
	queued := false
	server.SetAndroidQueueAction(func(_ context.Context, id uint) error { queued = id == video.ID; return nil })
	if call("POST", prefix+"queue", `{}`, key).Code != 200 || !queued {
		t.Fatal("queue did not receive selected id")
	}
	body := `{"mode":"record","version":"` + info.Version + `"}`
	if call("POST", remove, body, "").Code != 403 || call("POST", remove, strings.Replace(body, info.Version, strings.Repeat("0", 64), 1), key).Code != 412 || call("POST", remove, strings.Replace(body, "record", "permanent", 1), key).Code != 400 {
		t.Fatal("unsafe removal")
	}
	if call("POST", remove, body, key).Code != 200 || call("GET", detail, "", key).Code != 404 || call("POST", remove, body, key).Code != 404 {
		t.Fatal("record not removed")
	}
	if _, err := os.Stat(video.Path); err != nil {
		t.Fatal("original must remain")
	}
	entries, err := server.feed.videoService.ListTrashEntries()
	if err != nil || len(entries) != 1 || entries[0].Mode != models.TrashModeRecordOnly {
		t.Fatal("no recoverable trash entry")
	}
	if _, err = server.feed.videoService.RestoreTrashEntry(entries[0].ID); err != nil {
		t.Fatal(err)
	}
	if call("POST", remove, strings.Replace(body, `"record"`, `"trash"`, 1), key).Code != 200 {
		t.Fatal("could not move fixture to trash")
	}
	entries, err = server.feed.videoService.ListTrashEntries()
	if err != nil || len(entries) != 1 || entries[0].Mode != models.TrashModeTrash || !entries[0].FileMoved {
		t.Fatal("file move not recoverable")
	}
	if _, err = os.Lstat(video.Path); !os.IsNotExist(err) {
		t.Fatal("file still at original location")
	}
	if _, err = server.feed.videoService.RestoreTrashEntry(entries[0].ID); err != nil {
		t.Fatal(err)
	}
	if _, err = os.Stat(video.Path); err != nil || call("GET", detail, "", key).Code != 200 {
		t.Fatal("restored fixture not available")
	}
}

func TestAndroidExploreUnwatchedPriorityAndDetailsPosition(t *testing.T) {
	server, key, base := androidFixture(t)
	unwatchedIDs := map[uint]bool{base.ID: true}
	var extraUnwatched []uint
	for i := 0; i < 12; i++ {
		name := fmt.Sprintf("Unwatched-%d.mp4", i)
		row := models.Video{Name: name, Directory: base.Directory, Path: filepath.Join(base.Directory, name), Duration: 120}
		if err := database.DB.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
		unwatchedIDs[row.ID] = true
		extraUnwatched = append(extraUnwatched, row.ID)
	}
	nonUnwatchedIDs := map[uint]bool{}
	var watchedWithPos, resumableVideo models.Video
	for i := 0; i < 4; i++ {
		name := fmt.Sprintf("Watched-%d.mp4", i)
		row := models.Video{Name: name, Directory: base.Directory, Path: filepath.Join(base.Directory, name), Duration: 120, IsWatched: true, WatchPositionSeconds: 18}
		if err := database.DB.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
		nonUnwatchedIDs[row.ID] = true
		if i == 0 {
			watchedWithPos = row
		}
	}
	for i := 0; i < 4; i++ {
		name := fmt.Sprintf("Resumable-%d.mp4", i)
		row := models.Video{Name: name, Directory: base.Directory, Path: filepath.Join(base.Directory, name), Duration: 120, WatchPositionSeconds: 32}
		if err := database.DB.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
		nonUnwatchedIDs[row.ID] = true
		if i == 0 {
			resumableVideo = row
		}
	}

	// 未看 >= 12：explore 视频应全部从未看中出。
	page, err := server.androidBrowse(context.Background(), "explore", "video", "", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(page.Items) != 12 {
		t.Fatalf("expected 12 explore videos, got %d", len(page.Items))
	}
	for _, item := range page.Items {
		if !unwatchedIDs[item.ID] {
			t.Fatalf("explore returned non-unwatched video %d when 13 unwatched exist", item.ID)
		}
	}

	// 将 8 条未看改为已看（剩余 5 条未看）：应先出全部 5 条未看，再用 7 条已看/继续观看补满 12 条。
	for _, id := range extraUnwatched[:8] {
		if err := database.DB.Model(&models.Video{}).Where("id = ?", id).Update("is_watched", true).Error; err != nil {
			t.Fatal(err)
		}
		delete(unwatchedIDs, id)
		nonUnwatchedIDs[id] = true
	}
	page, err = server.androidBrowse(context.Background(), "explore", "video", "", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(page.Items) != 12 {
		t.Fatalf("expected 12 explore videos with fallback, got %d", len(page.Items))
	}
	seen := map[uint]bool{}
	for i, item := range page.Items {
		if seen[item.ID] {
			t.Fatalf("duplicate video %d in explore", item.ID)
		}
		seen[item.ID] = true
		if i < 5 && !unwatchedIDs[item.ID] {
			t.Fatalf("slot %d should be unwatched video, got %d", i, item.ID)
		}
		if i >= 5 && !nonUnwatchedIDs[item.ID] {
			t.Fatalf("slot %d should be watched/resumable fallback, got %d", i, item.ID)
		}
	}

	// details 对已看片不返回残留旧断点，仅对继续观看返回 position。
	getDetail := func(videoID uint) (bool, float64) {
		req := shortFeedRequest(http.MethodGet, fmt.Sprintf("/short-api/android/v1/details/video/%d", videoID), "", "127.0.0.1:5000")
		req.TLS = &tls.ConnectionState{}
		req.Header.Set("X-CineInsight-Viewer", key)
		rec := httptest.NewRecorder()
		server.Handler().ServeHTTP(rec, req)
		if rec.Code != 200 {
			t.Fatalf("details(%d) status=%d body=%s", videoID, rec.Code, rec.Body.String())
		}
		var payload struct {
			Watched  bool    `json:"watched"`
			Position float64 `json:"position"`
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &payload); err != nil {
			t.Fatal(err)
		}
		return payload.Watched, payload.Position
	}
	if watched, pos := getDetail(watchedWithPos.ID); !watched || pos != 0 {
		t.Fatalf("watched video details should hide stale position: watched=%v pos=%v", watched, pos)
	}
	if watched, pos := getDetail(resumableVideo.ID); watched || pos != 32 {
		t.Fatalf("resumable video details should return position=32: watched=%v pos=%v", watched, pos)
	}
	if watched, pos := getDetail(base.ID); watched || pos != 0 {
		t.Fatalf("unwatched video details should return position=0: watched=%v pos=%v", watched, pos)
	}
}
