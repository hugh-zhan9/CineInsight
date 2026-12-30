package services

import (
	"context"
	"fmt"
	"path/filepath"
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

func TestVideoEditCutSuggestionsChaptersAndAmbiguity(t *testing.T) {
	s, m := newFakeEditService(t)
	dir := t.TempDir()
	v := m.addFakeSource(t, dir, "Film.mkv", 1200000)
	other := m.addFakeSource(t, dir, "Another.mkv", 1200000)
	ctx := context.Background()
	s.readHashes = func(context.Context, string, string, int64, int64, int64) (editalign.Sequence, error) {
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
	s.readHashes = func(_ context.Context, _, _ string, start, window, step int64) (editalign.Sequence, error) {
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
	writeEditTestFile(t, metaPath, ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=8000\nEND=9000\ntitle=Credits\n")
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
	if err != nil || len(got.Suggestions) != 1 || got.Suggestions[0] != (EditCutSuggestion{Kind: "outro", StartMS: 8000, EndMS: 9000, Source: "chapter"}) {
		t.Fatalf("stale: %+v %v", got, err)
	}
}
