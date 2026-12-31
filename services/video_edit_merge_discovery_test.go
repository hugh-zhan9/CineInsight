package services

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"video-master/database"
	"video-master/models"
)

func TestMergeRotationSAR(t *testing.T) {
	s := &VideoEditService{goos: "linux"}
	rotated := editStream{Codec: "h264", Profile: "High", Width: 1920, Height: 1080,
		Rotation: 90, SampleAspectRatio: "N/A", FrameRate: "25/1", TimeBase: "1/1000"}
	same := rotated
	same.SampleAspectRatio = "0:1"
	unrotated := rotated
	unrotated.Rotation = 0
	portrait := unrotated
	portrait.Width, portrait.Height = 1080, 1920
	anamorphic := portrait
	anamorphic.Width, anamorphic.SampleAspectRatio = 720, "3:2"

	if editSameVideoSpec(&rotated, &unrotated) || !editSameVideoSpec(&rotated, &portrait) || !editSameVideoSpec(&rotated, &anamorphic) {
		t.Fatal("video specs must compare rotated, SAR-corrected display sizes")
	}
	sources := map[uint]*editSourceCtx{
		1: {video: models.Video{ID: 1, Name: "rotated.mp4"}, probe: editProbe{Video: &rotated, DurationMS: 1020}, ok: true},
		2: {video: models.Video{ID: 2, Name: "second.mp4"}, probe: editProbe{Video: &same, DurationMS: 1020}, ok: true},
	}
	recipe := EditRecipe{Merge: &EditMergeRecipe{Sources: []EditMergeSource{{VideoID: 1}, {VideoID: 2}}, WriteChapters: true}}
	for _, mode := range []string{"precise", "fast"} {
		plan, ok := s.buildMergePlan(&EditPreflight{}, mode, recipe, sources)
		w, h := 1080, 1920
		if mode == "fast" {
			w, h = h, w
		}
		if !ok || plan.Video.Width != w || plan.Video.Height != h || len(editFastReasons(plan, sources)) != 0 {
			t.Fatalf("%s: plan=%+v, fast reasons=%v", mode, plan.Video, editFastReasons(plan, sources))
		}
		wantChapters := []editPlanChapter{{0, 1040, "rotated"}, {1040, 2080, "second"}}
		if mode == "fast" {
			wantChapters = []editPlanChapter{{0, 1020, "rotated"}, {1020, 2040, "second"}}
		}
		if !slices.Equal(plan.Chapters, wantChapters) {
			t.Fatalf("%s chapters = %+v, want %+v", mode, plan.Chapters, wantChapters)
		}
	}
	sources[2].probe.Video = &unrotated
	pre := &EditPreflight{}
	plan, _ := s.buildMergePlan(pre, "precise", recipe, sources)
	if len(pre.SpecOptions) != 2 || pre.SpecOptions[0].Width != 1080 || pre.SpecOptions[0].Height != 1920 ||
		pre.SpecOptions[1].Width != 1920 || len(pre.Warnings) != 1 || pre.Warnings[0].Code != "scale" {
		t.Fatalf("spec options and warnings = %+v, %+v", pre.SpecOptions, pre.Warnings)
	}
	if reasons := editFastReasons(plan, sources); !slices.Contains(reasons, "来源视频旋转角度或像素比例不一致") ||
		!slices.Contains(reasons, "需要缩放画面") {
		t.Fatalf("fast reasons for mixed rotations = %v", reasons)
	}
	same.SampleAspectRatio = "4:3"
	sources[2].probe.Video = &same
	if reasons := editFastReasons(plan, sources); !slices.Contains(reasons, "来源视频旋转角度或像素比例不一致") {
		t.Fatalf("fast reasons for mixed SAR = %v", reasons)
	}
}

func TestFFMetadataChapters(t *testing.T) {
	got := buildFFMetadataChapters([]editPlanChapter{{0, 500, "a\\b=c;d#e\nf\rg"}, {500, 500, "skip"}, {500, 900, "第二章"}})
	want := ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=500\ntitle=a\\\\b\\=c\\;d\\#e\\\nf\\\rg\n" +
		"[CHAPTER]\nTIMEBASE=1/1000\nSTART=500\nEND=900\ntitle=第二章\n"
	if got != want {
		t.Fatalf("ffmetadata = %q, want %q", got, want)
	}
}

func TestShortVideoMergeDiscoverDirectories(t *testing.T) {
	s, _ := newFakeEditService(t)
	root := t.TempDir()
	alpha, beta, gamma := filepath.Join(root, "alpha"), filepath.Join(root, "beta"), filepath.Join(root, "gamma")
	excluded := filepath.Join(root, "excluded")
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("scan_exclude_paths", excluded).Error; err != nil {
		t.Fatal(err)
	}
	outside := root + "-outside"
	var rows []models.Video
	add := func(dir string, w, h int, seconds float64, stale bool) {
		name := fmt.Sprintf("Clip %d.mp4", len(rows)+1)
		rows = append(rows, models.Video{Directory: dir, Name: name, Path: filepath.Join(dir, name),
			Width: w, Height: h, Size: 10, Duration: seconds, IsStale: stale})
	}
	add(alpha, 640, 480, 15, false)
	add(alpha, 480, 640, 15, false)
	add(alpha, 480, 480, 15, false)
	add(alpha, 0, 0, 15, false)
	for _, dir := range []string{beta, gamma, excluded, outside} {
		add(dir, 0, 0, 40, false)
		add(dir, 0, 0, 60, false)
	}
	add(alpha, 0, 0, 61, false)
	add(alpha, 0, 0, 50, true)
	add(alpha, 0, 0, 0, false)
	add(alpha, 0, 0, 50, false)
	if err := database.DB.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Delete(&rows[len(rows)-1]).Error; err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	noRoots, err := s.DiscoverShortVideoMergeDirs(ctx, ShortVideoMergeDiscoveryRequest{})
	if err != nil || len(noRoots.Directories) != 0 {
		t.Fatalf("no roots: %+v, %v", noRoots, err)
	}
	if err := database.DB.Create(&models.ScanDirectory{Path: root}).Error; err != nil {
		t.Fatal(err)
	}
	got, err := s.DiscoverShortVideoMergeDirs(ctx, ShortVideoMergeDiscoveryRequest{})
	if err != nil || len(got.Directories) != 3 || got.MaxDurationSeconds != 60 || got.MinCount != 2 {
		t.Fatalf("discovery = %+v, %v", got, err)
	}
	wantFirst := ShortVideoMergeDirSummary{Directory: alpha, Name: "alpha", VideoCount: 4,
		TotalDurationSeconds: 60, TotalSizeBytes: 40, LandscapeCount: 1, PortraitCount: 1, SquareCount: 1, UnknownOrientationCount: 1}
	if got.Directories[0] != wantFirst || got.Directories[1].Directory != beta || got.Directories[2].Directory != gamma {
		t.Fatalf("directory summaries = %+v", got.Directories)
	}
	got, err = s.DiscoverShortVideoMergeDirs(ctx, ShortVideoMergeDiscoveryRequest{Keyword: "GAMMA", MaxDurationSeconds: 1801, MinCount: 1})
	if err != nil || len(got.Directories) != 1 || got.Directories[0].Directory != gamma || got.MaxDurationSeconds != 1800 || got.MinCount != 2 {
		t.Fatalf("filtered discovery = %+v, %v", got, err)
	}
	got, err = s.DiscoverShortVideoMergeDirs(ctx, ShortVideoMergeDiscoveryRequest{MaxDurationSeconds: 59.5})
	if err != nil || len(got.Directories) != 1 || got.Directories[0].Directory != alpha {
		t.Fatalf("fractional duration discovery = %+v, %v", got, err)
	}
}

func TestShortVideoMergePreviewAndSort(t *testing.T) {
	s, media := newFakeEditService(t)
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&models.ScanDirectory{Path: dir}).Error; err != nil {
		t.Fatal(err)
	}
	names := []string{"Clip 1.mp4", "Clip 2.mp4", "Clip 10.mp4", "Clip 11.mp4", "Clip 20.mp4", "Clip 21.mp4", "Clip 22.mp4"}
	var ids []uint
	for i, name := range names {
		video := media.addFakeSource(t, dir, name, 4000)
		if err := database.DB.Model(&video).Update("duration", 4).Error; err != nil {
			t.Fatal(err)
		}
		mod := time.Date(2024, time.March, 10-i, 12, 0, 0, 0, time.UTC)
		mustSetFileModTime(t, video.Path, mod)
		ns := mod.UnixNano()
		if err := database.DB.Create(&models.VideoTechnicalMetadata{VideoID: video.ID, SuccessfulSourceModTimeNS: &ns}).Error; err != nil {
			t.Fatal(err)
		}
		w, h := 320, 180
		if i == 2 || i == 3 {
			w, h = 640+i*8, 360
		}
		raw := fakeEditProbeJSON(w, h, 4000, nil, 0)
		switch i {
		case 0:
			raw = strings.Replace(raw, `"format":{`, `"format":{"tags":{"CoM.ApPlE.QuIcKtImE.CrEaTiOnDaTe":"2024-03-01T12:00:00+02:00"},`, 1)
		case 4:
			raw = strings.Replace(raw, `"codec_type":"video"`, `"codec_type":"video","side_data_list":[{"side_data_type":"Display Matrix","rotation":90}]`, 1)
		case 5, 6:
			raw = strings.Replace(raw, `"codec_type":"video"`, `"codec_type":"video","color_primaries":"bt2020","color_transfer":"smpte2084"`, 1)
		}
		media.setProbe(video.Path, raw)
		ids = append(ids, video.ID)
	}
	ctx := context.Background()
	for _, tc := range []struct {
		mode      string
		want      [][]uint
		fast      []bool
		ungrouped []uint
	}{
		{"auto_spec", [][]uint{ids[:2], ids[2:4], ids[5:]}, []bool{true, false, true}, ids[4:5]},
		{"orientation", [][]uint{ids[:4], ids[5:]}, []bool{false, true}, ids[4:5]},
		{"single", [][]uint{ids[:5], ids[5:]}, []bool{false, true}, nil},
	} {
		got, err := s.PreviewShortVideoMergeDirectory(ctx, ShortVideoMergeDirPreviewRequest{Directory: dir, GroupMode: tc.mode})
		if err != nil || len(got.Groups) != len(tc.want) || !slices.Equal(got.UngroupedVideoIDs, tc.ungrouped) {
			t.Fatalf("%s preview = %+v, %v", tc.mode, got, err)
		}
		for i, clip := range got.Clips {
			if clip.VideoID != ids[i] {
				t.Fatalf("natural order = %+v", got.Clips)
			}
		}
		for i, g := range got.Groups {
			if !slices.Equal(g.VideoIDs, tc.want[i]) || g.FastEligible != tc.fast[i] ||
				(g.SuggestedMode == "fast") != tc.fast[i] || (g.FastIneligibleReason == "") != tc.fast[i] {
				t.Fatalf("%s group %d = %+v", tc.mode, i, g)
			}
		}
		if got.Clips[4].Orientation != "portrait" || got.Clips[4].DisplayWidth != 180 || got.Clips[0].RecordedAt != "2024-03-01T12:00:00+02:00" {
			t.Fatalf("unexpected clip metadata %+v", got.Clips)
		}
	}
	mtime, err := s.PreviewShortVideoMergeDirectory(ctx, ShortVideoMergeDirPreviewRequest{Directory: dir, SortBy: "mtime"})
	if err != nil || mtime.Clips[0].VideoID != ids[6] || mtime.Clips[6].VideoID != ids[0] {
		t.Fatalf("mtime preview = %+v, %v", mtime, err)
	}
	for _, sortBy := range []string{"recorded_at", "mtime", "natural", "duration"} {
		got, err := s.SortEditMergeSources(ctx, SortEditMergeSourcesRequest{VideoIDs: ids, SortBy: sortBy, Descending: true})
		first := ids[6]
		if sortBy == "mtime" {
			first = ids[0]
		} else if sortBy == "recorded_at" {
			first = ids[1]
		}
		if err != nil || len(got) != len(ids) || got[0].VideoID != first || got[0].ChapterTitle == "" {
			t.Fatalf("%s sort = %+v, %v", sortBy, got, err)
		}
	}
}

func TestShortVideoMergeChunks(t *testing.T) {
	preview := &ShortVideoMergeDirPreview{DirName: "Clips", GroupMode: "single"}
	probes := make(map[uint]editProbe)
	for id := uint(1); id <= 1001; id++ {
		preview.Clips = append(preview.Clips, ShortVideoMergeClipInfo{VideoID: id, Orientation: "square", DisplayWidth: 64, DisplayHeight: 64})
		probes[id] = editProbe{Video: &editStream{Codec: "h264", Width: 64, Height: 64}}
	}
	groupMergeClips(preview, probes)
	if len(preview.Groups) != 2 || len(preview.Groups[0].VideoIDs) != 500 || len(preview.Groups[1].VideoIDs) != 500 ||
		preview.Groups[1].VideoIDs[0] != 501 || !strings.Contains(preview.Groups[1].Label, "Part 2") ||
		!slices.Equal(preview.UngroupedVideoIDs, []uint{1001}) {
		t.Fatalf("groups=%d, ungrouped=%v", len(preview.Groups), preview.UngroupedVideoIDs)
	}
}

func TestMergeBatchLimitsAndRecipe(t *testing.T) {
	s, _ := newFakeEditService(t)
	ctx := context.Background()
	var rows []models.Video
	for i := 0; i < 500; i++ {
		path := filepath.Join("/clips", fmt.Sprintf("%03d.mp4", i))
		rows = append(rows, models.Video{Path: path, Name: filepath.Base(path)})
	}
	if err := database.DB.CreateInBatches(&rows, 20).Error; err != nil {
		t.Fatal(err)
	}
	var ids []uint
	for _, row := range rows {
		ids = append(ids, row.ID)
	}
	req := BatchMergeProjectCreateRequest{Groups: []BatchMergeGroupSpec{
		{Title: "test batch", Mode: "fast", VideoIDs: ids[:55], OutputBaseName: "  merged  ",
			ChapterTitles: map[uint]string{ids[0]: "  Opening  "}, SpecSourceVideoID: ids[1],
			WriteChapters: true, InheritCollections: true},
		{VideoIDs: ids},
	}}
	got, err := s.CreateBatchMergeProjects(ctx, req)
	if err != nil || len(got) != 2 {
		t.Fatalf("batch creation: %+v, %v", got, err)
	}
	saved, err := s.GetProject(ctx, got[0].ID)
	if err != nil {
		t.Fatal(err)
	}
	r := saved.Recipe.Merge
	if saved.Title != "test batch" || saved.Mode != "fast" || saved.Revision != 1 || saved.Status != models.VideoEditStatusDraft ||
		len(r.Sources) != 55 || r.Sources[0].ChapterTitle != "Opening" || r.OutputBaseName != "merged" ||
		!r.WriteChapters || r.InheritTags || !r.InheritCollections || r.SpecSourceVideoID != ids[1] ||
		len(got[1].Recipe.Merge.Sources) != 500 {
		t.Fatalf("unexpected batch draft: %+v, %+v", saved, r)
	}
	recipe := got[1].Recipe
	for _, id := range ids {
		for output := range 10 {
			recipe.Tracks.Audio = append(recipe.Tracks.Audio, EditTrackChoice{Output: output, VideoID: id, Choice: EditTrackChoiceStream})
		}
	}
	if err := validateEditRecipeStructure(models.VideoEditKindMerge, recipe); err != nil {
		t.Fatal(err)
	}
	tooMany := append(ids, 999999)
	req.Groups[1].VideoIDs = tooMany
	if _, err := s.CreateBatchMergeProjects(ctx, req); VideoEditErrorCode(err) != "recipe_invalid" {
		t.Fatalf("501 clips: %v", err)
	}
	var count int64
	if err := database.DB.Model(&models.VideoEditProject{}).Count(&count).Error; err != nil || count != 2 {
		t.Fatalf("unexpected project count %d, %v", count, err)
	}
	old, err := parseEditRecipe(`{"merge":{"sources":[{"video_id":1},{"video_id":2}]}}`)
	if err != nil || old.Merge.WriteChapters || old.Merge.InheritTags || old.Merge.InheritCollections {
		t.Fatalf("legacy recipe = %+v, %v", old.Merge, err)
	}
}

func TestVideoEditMergePreflightProbeConcurrency(t *testing.T) {
	s, media := newFakeEditService(t)
	dir := t.TempDir()
	var ids []uint
	for i := range 8 {
		video := media.addFakeSource(t, dir, fmt.Sprintf("%d.mp4", i), 4000)
		ids = append(ids, video.ID)
	}
	var active, peak atomic.Int32
	release := make(chan struct{})
	s.runOutput = func(ctx context.Context, name string, args []string) (string, string, error) {
		n := active.Add(1)
		defer active.Add(-1)
		for old := peak.Load(); n > old && !peak.CompareAndSwap(old, n); old = peak.Load() {
		}
		if n == 4 {
			select {
			case <-release:
			default:
				close(release)
			}
		}
		select {
		case <-release:
			return media.output(ctx, name, args)
		case <-ctx.Done():
			return "", "", ctx.Err()
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	pre := &EditPreflight{}
	if _, err := s.collectEditSources(ctx, pre, ids); err != nil || peak.Load() != 4 || len(pre.Sources) != len(ids) {
		t.Fatalf("preflight: peak=%d sources=%d, err=%v", peak.Load(), len(pre.Sources), err)
	}
	for i, source := range pre.Sources {
		if source.VideoID != ids[i] {
			t.Fatalf("source order changed: %v", pre.Sources)
		}
	}
	ctx, cancelProbe := context.WithCancel(context.Background())
	var probes atomic.Int32
	s.runOutput = func(ctx context.Context, _ string, _ []string) (string, string, error) {
		if probes.Add(1) == 4 {
			cancelProbe()
		}
		<-ctx.Done()
		return "", "", ctx.Err()
	}
	defer cancelProbe()
	if _, err := s.collectEditSources(ctx, &EditPreflight{}, ids); !errors.Is(err, context.Canceled) || probes.Load() != 4 {
		t.Fatalf("cancelled preflight: probes=%d, err=%v", probes.Load(), err)
	}
}

func TestVideoEditMergeEmbeddedChaptersAndInheritance(t *testing.T) {
	ffmpeg, ffprobe := requireEditFFmpeg(t)
	s := newRealEditService(t)
	ctx := context.Background()
	dir := t.TempDir()
	// Keep fixtures small, but exceed the library's one-minute automatic short-tag threshold on merge.
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("short_feed_max_duration_minutes", 1).Error; err != nil {
		t.Fatal(err)
	}
	var videos []models.Video
	for _, name := range []string{"第一集.mp4", "第二集.mp4"} {
		path := filepath.Join(dir, name)
		runFixtureCommand(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "color=red:s=96x64:r=2:d=31",
			"-vf", "setsar=4/3", "-threads", "1", "-c:v", "libx264", path)
		videos = append(videos, insertEditVideo(t, path))
	}
	tags := []models.Tag{{Name: "from one"}, {Name: "from two"}}
	if err := database.DB.Create(&tags).Error; err != nil {
		t.Fatal(err)
	}
	automatic, err := ensureShortVideoAutomaticTag(database.DB, true)
	if err != nil {
		t.Fatal(err)
	}
	for i, video := range videos {
		if err := database.DB.Exec("INSERT INTO video_tags (video_id, tag_id) VALUES (?, ?), (?, ?)",
			video.ID, tags[i].ID, video.ID, automatic.ID).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := database.DB.Exec("INSERT INTO video_tags (video_id, tag_id) VALUES (?, ?)", videos[1].ID, tags[0].ID).Error; err != nil {
		t.Fatal(err)
	}
	collections := NewCollectionService(t.TempDir())
	collection, err := collections.CreateCollection("chapters", "")
	if err != nil {
		t.Fatal(err)
	}
	ids := []uint{videos[0].ID, videos[1].ID}
	if err := collections.AddCollectionVideos(collection.ID, ids); err != nil {
		t.Fatal(err)
	}
	view := mustEditProject(t, s, models.VideoEditKindMerge, ids...)
	if recipe := view.Recipe.Merge; !recipe.WriteChapters || !recipe.InheritTags || !recipe.InheritCollections {
		t.Fatalf("new merge defaults = %+v", recipe)
	}
	view = mustUpdateRecipe(t, s, view, func(recipe *EditRecipe) {
		recipe.Merge.OutputBaseName = "  My compilation  "
	})
	queueAllAcknowledged(t, s, view.ID)
	done := waitEditProject(t, s, view.ID, time.Minute, models.VideoEditStatusCompleted, models.VideoEditStatusFailed)
	if done.Status != models.VideoEditStatusCompleted {
		t.Fatalf("merge failed: %+v", done.Items)
	}
	output, path := outputPathOf(t, done, 1)
	if filepath.Base(path) != "My compilation.mp4" {
		t.Fatalf("output name = %s", filepath.Base(path))
	}
	var chapters struct {
		Chapters []struct {
			Start string            `json:"start_time"`
			End   string            `json:"end_time"`
			Tags  map[string]string `json:"tags"`
		} `json:"chapters"`
	}
	raw := runFixtureCommand(t, ffprobe, "-v", "error", "-show_chapters", "-of", "json", path)
	if err := json.Unmarshal([]byte(raw), &chapters); err != nil || len(chapters.Chapters) != 2 {
		t.Fatalf("chapters: %v, %s", err, raw)
	}
	if a, b := chapters.Chapters[0], chapters.Chapters[1]; a.Tags["title"] != "第一集" || b.Tags["title"] != "第二集" ||
		a.Start != "0.000000" || a.End != "31.000000" || b.Start != a.End || b.End != "62.000000" {
		t.Fatalf("chapters: %s", raw)
	}
	probed := probeOutputFile(t, ffprobe, path)
	pixels := runFixtureCommand(t, ffmpeg, "-v", "error", "-i", path, "-frames:v", "1", "-vf", "crop=2:2:0:0,format=gray", "-f", "rawvideo", "pipe:1")
	if probed.width != 128 || probed.height != 64 || len(pixels) != 4 || pixels[0] < 40 {
		t.Fatalf("anamorphic output = %dx%d, corner pixels = %v", probed.width, probed.height, []byte(pixels))
	}
	if err := s.probe.Refresh(ctx, output.ID); err != nil {
		t.Fatal(err)
	}
	var meta models.VideoTechnicalMetadata
	if err := database.DB.First(&meta, output.ID).Error; err != nil || meta.ChaptersJSON == nil ||
		!strings.Contains(*meta.ChaptersJSON, "第一集") || !strings.Contains(*meta.ChaptersJSON, "第二集") {
		t.Fatalf("chapter snapshot = %+v, %v", meta, err)
	}
	var inherited []uint
	if err := database.DB.Table("video_tags").Where("video_id = ? AND tag_id IN ?", output.ID, []uint{tags[0].ID, tags[1].ID, automatic.ID}).
		Order("tag_id").Pluck("tag_id", &inherited).Error; err != nil || !slices.Equal(inherited, []uint{tags[0].ID, tags[1].ID}) {
		t.Fatalf("inherited tags: %v, %v", inherited, err)
	}
	var member models.CollectionVideo
	if err := database.DB.Where("collection_id = ? AND video_id = ?", collection.ID, output.ID).First(&member).Error; err != nil || member.Position != 3 {
		t.Fatalf("collection member: %+v, %v", member, err)
	}
}

func TestShortVideoMergeGroupFrameRateTitles(t *testing.T) {
	var clips []ShortVideoMergeClipInfo
	probes := map[uint]editProbe{}
	for i, rate := range []string{"25/1", "25/1", "30000/1001", "30000/1001"} {
		id := uint(i + 1)
		clips = append(clips, ShortVideoMergeClipInfo{VideoID: id, Orientation: "landscape", DisplayWidth: 1280, DisplayHeight: 720, FrameRate: rate})
		probes[id] = editProbe{Video: &editStream{Codec: "h264", Width: 1280, Height: 720, FrameRate: rate}}
	}
	const base = "Trip 横屏 SDR · 1280×720"
	for _, tc := range []struct {
		mode string
		want []string
	}{
		{"auto_spec", []string{base + " · 25 帧/秒", base + " · 29.97 帧/秒"}},
		{"orientation", []string{base}},
		{"single", []string{base}},
	} {
		preview := &ShortVideoMergeDirPreview{DirName: "Trip", GroupMode: tc.mode, Clips: clips}
		groupMergeClips(preview, probes)
		var titles []string
		for _, group := range preview.Groups {
			titles = append(titles, group.SuggestedTitle)
		}
		if !slices.Equal(titles, tc.want) {
			t.Errorf("%s titles=%q, want %q", tc.mode, titles, tc.want)
		}
	}
}
