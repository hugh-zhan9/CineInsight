package services

import (
	"context"
	"errors"
	"fmt"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"video-master/database"
	"video-master/models"
	"video-master/services/editalign"
)

func TestVideoEditCutSuggestionsEpisodes(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	dir := t.TempDir()
	master := makeAnalysisMaster(t, ffmpeg, dir, 32)
	var first uint
	for i := 0; i < 3; i++ {
		path := filepath.Join(dir, fmt.Sprintf("Studio.S01E%02d.mkv", i+1))
		// 每集开场长度不同。低帧率纯色正片把两段共享画面分隔到独立窗口。
		runAnalysisFFmpeg(t, ffmpeg, "-i", master, "-f", "lavfi", "-i", fmt.Sprintf("color=black:s=160x90:r=8:d=%d", 4+i), "-f", "lavfi", "-i", "color=black:s=160x90:r=8:d=900", "-f", "lavfi", "-i", "color=black:s=160x90:r=8:d=4",
			"-filter_complex", "[0:v]fps=8,scale=160:90,setsar=1,split[a][b];[a]trim=end=13[op];[b]trim=start=16:end=29,setpts=PTS-STARTPTS[ed];[1:v][op][2:v][ed][3:v]concat=n=5:v=1:a=0[out]", "-map", "[out]", "-c:v", "libx264", "-preset", "ultrafast", "-threads", "2", "-g", "16", path)
		v := insertEditVideo(t, path)
		if i == 0 {
			first = v.ID
		}
	}
	got, err := s.CutSuggestions(context.Background(), first)
	if err != nil || len(got.Suggestions) != 2 {
		t.Fatalf("cuts: %+v %v", got, err)
	}
	for i, kind := range []string{"intro", "outro"} {
		v := got.Suggestions[i]
		if v.Kind != kind || v.Source != "episodes" || v.MatchedWith != 2 {
			t.Fatalf("match: %+v", v)
		}
		start := []int64{4000, 917000}[i]
		requireWithin(t, kind+" start", v.StartMS, start, 250)
		requireWithin(t, kind+" end", v.EndMS, start+13000, 250)
	}
}

func TestVideoEditCutSuggestionsShortEpisodes(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	dir := t.TempDir()
	// 母带前两段各 20 秒的运动画面分别作片头、片尾，其余画面每集独占。
	master := makeAnalysisMaster(t, ffmpeg, dir, 280)
	episodes := []struct {
		duration, introStart int64
		id                   uint
	}{
		{duration: 108000, introStart: 3000},
		{duration: 120000, introStart: 5000},
		{duration: 132000, introStart: 7000},
	}
	offset := int64(40000)
	for i, ep := range episodes {
		end := offset + ep.duration - 40000
		path := makeAnalysisCut(t, ffmpeg, dir, master, fmt.Sprintf("Short.S01E%02d", i+1), "160:90", []analysisSpan{
			{fromMS: offset, toMS: offset + ep.introStart},
			{fromMS: 0, toMS: 20000},
			{fromMS: offset + ep.introStart, toMS: end - 5000},
			{fromMS: 20000, toMS: 40000},
			{fromMS: end - 5000, toMS: end},
		})
		episodes[i].id = insertEditVideo(t, path).ID
		offset = end
	}
	for i, ep := range episodes {
		t.Run(fmt.Sprintf("episode%d", i+1), func(t *testing.T) {
			got, err := s.CutSuggestions(context.Background(), ep.id)
			if err != nil || len(got.Suggestions) != 2 {
				t.Fatalf("expected both intro and outro: %+v %v", got, err)
			}
			for j, kind := range []string{"intro", "outro"} {
				suggestion := got.Suggestions[j]
				if suggestion.Kind != kind || suggestion.Source != "episodes" {
					t.Fatalf("unexpected suggestion: %+v", suggestion)
				}
				start := []int64{ep.introStart, ep.duration - 25000}[j]
				requireWithin(t, kind+" start", suggestion.StartMS, start, 1000)
				requireWithin(t, kind+" end", suggestion.EndMS, start+20000, 1000)
			}
		})
	}
}

func TestVideoEditCutSuggestionsChaptersAndAmbiguity(t *testing.T) {
	s, m := newFakeEditService(t)
	dir := t.TempDir()
	v := m.addFakeSource(t, dir, "Film.mkv", 1200000)
	other := m.addFakeSource(t, dir, "Another.mkv", 1200000)
	ctx := context.Background()
	s.readHashes = func(context.Context, string, string, int64, int64, int64, func(float64)) (editalign.Sequence, error) {
		t.Fatal("non-episode comparison")
		return editalign.Sequence{}, nil
	}
	size, mod, err := editFileFingerprint(v.Path)
	if err != nil {
		t.Fatal(err)
	}
	chapters := `[{"title":"Chapter 01","start_ms":0,"end_ms":10000},{"title":"ED","start_ms":20000,"end_ms":30000},{"title":"OP","start_ms":1100000,"end_ms":1110000}]`
	meta := models.VideoTechnicalMetadata{VideoID: v.ID, SuccessfulSourceSize: &size, SuccessfulSourceModTimeNS: &mod, ChaptersJSON: &chapters}
	if err := database.DB.Create(&meta).Error; err != nil {
		t.Fatal(err)
	}
	got, err := s.CutSuggestions(ctx, v.ID)
	if err != nil || got.Suggestions == nil || len(got.Suggestions) != 0 {
		t.Fatalf("numbered: %+v %v", got, err)
	}
	collection := models.MediaCollection{Name: "Film", NormalizedName: "film"}
	if err := database.DB.Create(&collection).Error; err != nil {
		t.Fatal(err)
	}
	for i, id := range []uint{v.ID, other.ID} {
		if err := database.DB.Create(&models.CollectionVideo{VideoID: id, CollectionID: collection.ID, Position: i + 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	chapters = `[{"title":"OP","start_ms":5000,"end_ms":50000}]`
	if err := database.DB.Save(&meta).Error; err != nil {
		t.Fatal(err)
	}
	calls := 0
	s.readHashes = func(_ context.Context, _, _ string, start, window, step int64, progress func(float64)) (editalign.Sequence, error) {
		if start != 900000 || window != 300000 {
			t.Fatalf("unexpected window %d %d", start, window)
		}
		calls++
		return editalign.Sequence{StepMS: step}, nil
	}
	s.detectIntros = func(_ context.Context, src []editalign.Source, _ editalign.IntroOptions) ([]editalign.IntroResult, error) {
		if len(src) != 2 || src[0].Hashes.StartMS != 900000 {
			t.Fatal("missing outro offset")
		}
		return []editalign.IntroResult{{SourceID: v.ID, Status: editalign.IntroAmbiguous, StartMS: 1000000, EndMS: 1100000}}, nil
	}
	got, err = s.CutSuggestions(ctx, v.ID)
	if err != nil || calls != 2 || len(got.Suggestions) != 1 || got.Suggestions[0] != (EditCutSuggestion{Kind: "intro", Source: "chapter", StartMS: 5000, EndMS: 50000}) {
		t.Fatalf("priority: %+v %v calls=%d", got, err, calls)
	}
}

func TestVideoEditCutSuggestionsStaleChapters(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	dir := t.TempDir()
	metaPath := filepath.Join(dir, "chapters.txt")
	writeEditTestFile(t, metaPath, ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=8000\nEND=9800\ntitle=Credits\n")
	path := filepath.Join(dir, "film.mkv")
	runAnalysisFFmpeg(t, ffmpeg, "-f", "lavfi", "-i", "color=s=160x90:r=5:d=10", "-i", metaPath, "-map_chapters", "1", "-c:v", "libx264", path)
	v := insertEditVideo(t, path)
	size, mod, err := editFileFingerprint(path)
	if err != nil {
		t.Fatal(err)
	}
	mod--
	stale := `[{"title":"片头","start_ms":0,"end_ms":1000}]`
	if err := database.DB.Create(&models.VideoTechnicalMetadata{VideoID: v.ID, SuccessfulSourceSize: &size, SuccessfulSourceModTimeNS: &mod, ChaptersJSON: &stale}).Error; err != nil {
		t.Fatal(err)
	}
	got, err := s.CutSuggestions(context.Background(), v.ID)
	if err != nil || len(got.Suggestions) != 1 || got.Suggestions[0] != (EditCutSuggestion{Kind: "outro", StartMS: 8000, EndMS: 9800, Source: "chapter"}) {
		t.Fatalf("stale: %+v %v", got, err)
	}
}

func TestVideoEditCutSuggestionsBadNeighbors(t *testing.T) {
	s, m := newFakeEditService(t)
	dir := t.TempDir()
	current := m.addFakeSource(t, dir, "Series.S01E10.mkv", 1200000)
	offline := m.addFakeSource(t, dir, "Series.S01E09.mkv", 1200000)
	broken := m.addFakeSource(t, dir, "Series.S01E11.mkv", 1200000)
	lost := m.addFakeSource(t, dir, "Series.S01E12.mkv", 1200000)
	good := m.addFakeSource(t, dir, "Series.S01E08.mkv", 1200000)
	delete(m.probes, offline.Path)
	s.grayReader = func(_, path string, _ int) editalign.GrayFrameReader {
		return func(context.Context, int64, int64) ([]editalign.GrayFrame, error) {
			if path == lost.Path {
				return nil, errors.New("drive disconnected")
			}
			return nil, nil
		}
	}
	var failCurrent error
	s.readHashes = func(_ context.Context, _, path string, start, dur, step int64, progress func(float64)) (editalign.Sequence, error) {
		switch path {
		case offline.Path:
			t.Fatal("unprobeable source compared")
		case broken.Path:
			return editalign.Sequence{}, errors.New("corrupt frames")
		case current.Path:
			if failCurrent != nil {
				return editalign.Sequence{}, failCurrent
			}
		}
		return editalign.Sequence{StartMS: start, StepMS: step}, nil
	}
	s.detectIntros = func(ctx context.Context, src []editalign.Source, _ editalign.IntroOptions) ([]editalign.IntroResult, error) {
		for _, v := range src {
			if _, err := v.Frames(ctx, 0, 1000); err != nil {
				return nil, err
			}
		}
		if len(src) != 2 || src[0].ID != current.ID || src[1].ID != good.ID {
			t.Fatalf("bad comparison group: %+v", src)
		}
		if src[0].Hashes.StartMS == 0 {
			return []editalign.IntroResult{{SourceID: current.ID, Status: editalign.IntroUndetected}}, nil
		}
		return []editalign.IntroResult{{SourceID: current.ID, Status: editalign.IntroDetected, StartMS: 1100000, EndMS: 1150000, MatchedWith: 1}}, nil
	}
	ctx := context.Background()
	got, err := s.CutSuggestions(ctx, current.ID)
	if err != nil || len(got.Suggestions) != 1 || got.Suggestions[0].Kind != "outro" || got.Suggestions[0].MatchedWith != 1 {
		t.Fatalf("healthy match lost: %+v %v", got, err)
	}
	failCurrent = errors.New("corrupt current")
	if _, err := s.CutSuggestions(ctx, current.ID); VideoEditErrorCode(err) != "analysis_failed" {
		t.Fatal(err)
	}
	size, mod, err := editFileFingerprint(current.Path)
	if err != nil {
		t.Fatal(err)
	}
	chapters := `[{"title":"OP","start_ms":0,"end_ms":60000}]`
	if err := database.DB.Create(&models.VideoTechnicalMetadata{VideoID: current.ID, SuccessfulSourceSize: &size, SuccessfulSourceModTimeNS: &mod, ChaptersJSON: &chapters}).Error; err != nil {
		t.Fatal(err)
	}
	for _, failure := range []error{failCurrent, context.DeadlineExceeded, nil} {
		failCurrent = failure
		if failure == nil {
			delete(m.probes, good.Path)
		}
		got, err = s.CutSuggestions(ctx, current.ID)
		if err != nil || len(got.Suggestions) != 1 || got.Suggestions[0] != (EditCutSuggestion{Kind: "intro", Source: "chapter", EndMS: 60000}) {
			t.Fatalf("lost chapter: %+v %v", got, err)
		}
	}
	run, cancel := context.WithCancel(ctx)
	defer cancel()
	s.readHashes = func(context.Context, string, string, int64, int64, int64, func(float64)) (editalign.Sequence, error) {
		cancel()
		return editalign.Sequence{}, context.Canceled
	}
	if got, err := s.CutSuggestions(run, current.ID); !errors.Is(err, context.Canceled) || got != nil {
		t.Fatalf("client cancelled: %+v %v", got, err)
	}
}

func TestVideoEditCutNeighborsSeasonAndVersions(t *testing.T) {
	s, m := newFakeEditService(t)
	dir := t.TempDir()
	// 片库先导入第一季和远集，最近的同季剧集最后导入。
	names := []string{"S01E01", "S01E02", "S01E03", "S01E04", "S03E10.1080p", "S03E10", "S03E30", "S03E07", "S03E11", "S03E12"}
	var videos []models.Video
	for _, name := range names {
		videos = append(videos, m.addFakeSource(t, dir, "Show."+name+".mkv", 1200000))
	}
	sc, err := s.editFrameSource(context.Background(), videos[5].ID)
	if err != nil {
		t.Fatal(err)
	}
	check := func(want ...uint) {
		t.Helper()
		got, err := cutNeighbors(database.DB, sc)
		if err != nil {
			t.Fatal(err)
		}
		var ids []uint
		for _, v := range got {
			ids = append(ids, v.ID)
		}
		if !slices.Equal(ids, want) {
			t.Fatalf("neighbors %v want %v", ids, want)
		}
	}
	check(videos[8].ID, videos[9].ID, videos[7].ID, videos[6].ID)
	collection := models.MediaCollection{Name: "Show", NormalizedName: "show"}
	if err := database.DB.Create(&collection).Error; err != nil {
		t.Fatal(err)
	}
	for i, v := range videos {
		if err := database.DB.Create(&models.CollectionVideo{CollectionID: collection.ID, VideoID: v.ID, Position: i + 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	check(videos[8].ID, videos[9].ID, videos[7].ID, videos[6].ID)
	// 同季只有三集可用时才补入另一季。
	if err := database.DB.Delete(&videos[6]).Error; err != nil {
		t.Fatal(err)
	}
	got, err := cutNeighbors(database.DB, sc)
	if err != nil || len(got) != 4 || got[0].ID != videos[8].ID || got[1].ID != videos[9].ID || got[2].ID != videos[7].ID || !strings.Contains(got[3].Path, "Show.S01E") {
		t.Fatalf("cross-season: %+v %v", got, err)
	}
}

func TestVideoEditCutNeighborsCollectionPosition(t *testing.T) {
	s, m := newFakeEditService(t)
	dir := t.TempDir()
	collection := models.MediaCollection{Name: "Anthology", NormalizedName: "anthology"}
	if err := database.DB.Create(&collection).Error; err != nil {
		t.Fatal(err)
	}
	byPosition := map[int]uint{}
	for _, pos := range []int{1, 2, 3, 4, 50, 46, 53, 48, 51} {
		v := m.addFakeSource(t, dir, fmt.Sprintf("film%d.mkv", pos), 1200000)
		byPosition[pos] = v.ID
		if err := database.DB.Create(&models.CollectionVideo{CollectionID: collection.ID, VideoID: v.ID, Position: pos}).Error; err != nil {
			t.Fatal(err)
		}
	}
	sc, err := s.editFrameSource(context.Background(), byPosition[50])
	if err != nil {
		t.Fatal(err)
	}
	got, err := cutNeighbors(database.DB, sc)
	if err != nil || len(got) != 4 {
		t.Fatalf("neighbors: %+v %v", got, err)
	}
	for i, pos := range []int{51, 48, 53, 46} {
		if got[i].ID != byPosition[pos] {
			t.Fatalf("expected position %d at index %d, got %s", pos, i, got[i].Path)
		}
	}
}

// 同一段 13 秒片尾，前两集分别以 3 帧和 6 帧黑画面收尾，第三集后接 2 秒彩蛋。
func TestVideoEditOutroEnd(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	ctx := context.Background()
	dir := studioScanDir(t)
	master := makeAnalysisMaster(t, ffmpeg, dir, 13)
	var ids []uint
	for i, ep := range []struct{ lead, tail string }{
		{"74.60", "color=black:s=160x90:r=25:d=0.12"},
		{"80.36", "color=black:s=160x90:r=25:d=0.24"},
		{"68.00", "testsrc2=s=160x90:r=25:d=2"},
	} {
		path := filepath.Join(dir, fmt.Sprintf("Outro.S01E%02d.mp4", i+1))
		runAnalysisFFmpeg(t, ffmpeg, "-f", "lavfi", "-i", "color=black:s=160x90:r=25:d="+ep.lead, "-i", master, "-f", "lavfi", "-i", ep.tail,
			"-filter_complex", "[1:v]scale=160:90,setsar=1[ed];[0:v][ed][2:v]concat=n=3:v=1:a=0[out]", "-map", "[out]", "-c:v", "libx264", "-threads", "2", "-preset", "ultrafast", "-g", "25", path)
		ids = append(ids, insertEditVideo(t, path).ID)
	}
	want := []int64{87720, 93600, 81000}
	t.Run("single", func(t *testing.T) {
		for i, id := range ids {
			got, err := s.CutSuggestions(ctx, id)
			if err != nil {
				t.Fatal(err)
			}
			if len(got.Suggestions) != 1 || got.Suggestions[0].Kind != "outro" || got.Suggestions[0].EndMS != want[i] {
				t.Errorf("episode %d: suggestions %+v, want outro end %d", i+1, got.Suggestions, want[i])
			}
		}
	})
	t.Run("season", func(t *testing.T) {
		opened, err := s.OpenProject(ctx, "trim_intro", ids)
		if err != nil {
			t.Fatal(err)
		}
		p := opened.Project
		if _, err := s.AnalyzeProject(ctx, EditAnalyzeRequest{ProjectID: p.ID, ExpectedRevision: p.Revision}); err != nil {
			t.Fatal(err)
		}
		done := waitEditAnalysis(t, s, p.ID)
		for i, item := range done.Recipe.TrimIntro.Items {
			cut := item.Cuts[1]
			j := slices.IndexFunc(done.Analysis.Cuts, func(c EditCutResult) bool { return c.VideoID == item.VideoID && c.Kind == "outro" })
			if cut.Kind != "outro" || cut.Status != "detected" || cut.EndMS != want[i] || j < 0 || done.Analysis.Cuts[j].EndMS != want[i] {
				t.Errorf("episode %d: cut %+v, want outro end %d", i+1, cut, want[i])
			}
		}
	})
}

func TestVideoEditOutroEndThreshold(t *testing.T) {
	s, m := newFakeEditService(t)
	fakeEditAnalysisReaders(s)
	dir := t.TempDir()
	a := m.addFakeSource(t, dir, "Limit.S01E01.mkv", 90499)
	b := m.addFakeSource(t, dir, "Limit.S01E02.mkv", 90500)
	s.detectIntros = func(context.Context, []editalign.Source, editalign.IntroOptions) ([]editalign.IntroResult, error) {
		return []editalign.IntroResult{
			{SourceID: b.ID, Status: editalign.IntroDetected, StartMS: 78000, EndMS: 90000},
			{SourceID: a.ID, Status: editalign.IntroDetected, StartMS: 78000, EndMS: 90000},
		}, nil
	}
	for _, tc := range []struct {
		id  uint
		end int64
	}{{a.ID, 90499}, {b.ID, 90000}} {
		got, err := s.CutSuggestions(context.Background(), tc.id)
		if err != nil || len(got.Suggestions) != 2 || got.Suggestions[0].EndMS != 90000 || got.Suggestions[1].EndMS != tc.end {
			t.Errorf("video %d: cuts %+v, err %v", tc.id, got, err)
		}
	}
}
