package services

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"video-master/database"
	"video-master/models"
	"video-master/services/editalign"
)

func studioScanDir(t *testing.T) string {
	t.Helper()
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&models.ScanDirectory{Path: dir}).Error; err != nil {
		t.Fatal(err)
	}
	return dir
}

func TestVideoEditStudioOpen(t *testing.T) {
	s, m := newFakeEditService(t)
	ctx := context.Background()
	dir := t.TempDir()
	a, b := m.addFakeSource(t, dir, "ep10.mkv", 9000), m.addFakeSource(t, dir, "ep2.mkv", 9000)
	for _, tc := range []struct {
		kind string
		n    int
	}{{"trim_intro", 1}, {"trim_intro", 201}, {"merge", 1}, {"merge", 501}, {"hd_replace", 1}, {"hd_replace", 3}, {"crop", 2}} {
		ids := make([]uint, tc.n)
		for i := range ids {
			ids[i] = uint(i + 1)
		}
		if _, err := s.OpenProject(ctx, tc.kind, ids); VideoEditErrorCode(err) != "recipe_invalid" {
			t.Errorf("%+v %v", tc, err)
		}
	}
	if _, err := s.OpenProject(ctx, "hd_replace", []uint{a.ID, a.ID}); VideoEditErrorCode(err) != "recipe_invalid" {
		t.Fatal(err)
	}
	for _, kind := range []string{"merge", "trim_intro", "hd_replace"} {
		type answer struct {
			r   *EditOpenProjectResult
			err error
		}
		ch := make(chan answer, 2)
		for range 2 {
			go func() { r, err := s.OpenProject(ctx, kind, []uint{a.ID, b.ID}); ch <- answer{r, err} }()
		}
		x, y := <-ch, <-ch
		if x.err != nil || y.err != nil || x.r.Created == y.r.Created || x.r.Project.ID != y.r.Project.ID {
			t.Fatalf("%s: %+v %+v", kind, x, y)
		}
		r, err := s.OpenProject(ctx, kind, []uint{b.ID, a.ID})
		if err != nil || r.Created != (kind == "hd_replace") || r.Created == (r.Project.ID == x.r.Project.ID) {
			t.Fatal(kind, r, err)
		}
		if merge := r.Project.Recipe.Merge; merge != nil && (!merge.WriteChapters || !merge.InheritTags || !merge.InheritCollections || merge.Sources[0].ChapterTitle != "ep2") {
			t.Fatal(merge)
		}
		if trim := r.Project.Recipe.TrimIntro; trim != nil && (!slices.Equal(trim.Targets, []string{"intro", "outro"}) || !slices.Equal(trim.Items[0].Cuts, []EditCut{{Kind: "intro"}, {Kind: "outro"}})) {
			t.Fatal(trim)
		}
		newer, err := s.DuplicateProject(ctx, x.r.Project.ID)
		if err != nil {
			t.Fatal(err)
		}
		if err := database.DB.Model(&models.VideoEditProject{}).Where("id = ?", newer.ID).Update("status", "analyzing").Error; err != nil {
			t.Fatal(err)
		}
		latest, err := s.OpenProject(ctx, kind, []uint{a.ID, b.ID})
		if err != nil || latest.Created || latest.Project.ID != newer.ID {
			t.Fatal(latest, err)
		}
	}
}

func TestVideoEditStudioVersions(t *testing.T) {
	s, m := newFakeEditService(t)
	ctx := context.Background()
	dir := studioScanDir(t)
	var ids []uint
	for i := 0; i < 10; i++ {
		ids = append(ids, m.addFakeSource(t, dir, fmt.Sprintf("%d.mkv", i), 5000).ID)
	}
	p := mustEditProject(t, s, "trim_intro", ids[:3]...)
	for i, id := range ids[:3] {
		item := models.VideoEditItem{ProjectID: p.ID, Seq: i + 1, Status: "completed", OutputVideoID: &ids[i+3], PlanJSON: fmt.Sprintf(`{"sources":[{"video_id":%d}]}`, id)}
		if err := database.DB.Create(&item).Error; err != nil {
			t.Fatal(err)
		}
	}
	g := NewVersionGroupService()
	for _, pair := range [][]uint{{ids[1], ids[6]}, {ids[2], ids[7]}, {ids[5], ids[8]}} {
		if _, err := g.Create(ctx, pair, ""); err != nil {
			t.Fatal(err)
		}
	}
	for i := 0; i < 2; i++ {
		view, err := s.GetProject(ctx, p.ID)
		if err != nil {
			t.Fatal(err)
		}
		r, err := g.LinkEditOutputs(ctx, view)
		if err != nil || r.Linked != 2-i*2 || r.Skipped != i*2 || len(r.Failed) != 1 || r.Failed[0].ItemID != view.Items[2].ID || r.Failed[0].Code != "version_member_conflict" {
			t.Fatal(r, err)
		}
	}
	for _, pair := range [][]uint{{ids[0], ids[3]}, {ids[1], ids[4], ids[6]}} {
		conflict, err := findVersionMemberConflict(database.DB, pair)
		if err != nil || conflict == nil || len(conflict.GroupIDs) != 1 || len(conflict.VideoIDs) != len(pair) {
			t.Fatal(conflict, err)
		}
	}
}

func TestVideoEditStudioCutValidation(t *testing.T) {
	s, m := newFakeEditService(t)
	ctx := context.Background()
	v := m.addFakeSource(t, t.TempDir(), "one.mkv", 10000)
	p := mustEditProject(t, s, "trim_intro", v.ID)
	manual := EditCut{Kind: "intro", Status: "manual", StartMS: 1000, EndMS: 4000}
	for _, invalid := range [][]EditCut{{manual, manual}, {{Kind: "other"}}, {{Kind: "intro", Status: "unknown"}}, {{Kind: "outro", Status: "skipped", EndMS: 100}}, {{Kind: "intro", Status: "manual"}}, {{Kind: "intro", Status: "detected", StartMS: -1, EndMS: 3}}} {
		r := EditTrimRecipe{Targets: []string{"intro"}, Items: []EditTrimItem{{VideoID: v.ID, Cuts: invalid}}}
		if err := validateTrimStructure(&r); VideoEditErrorCode(err) != "recipe_invalid" {
			t.Errorf("accepted %+v", invalid)
		}
	}
	for _, targets := range [][]string{{"other"}, {"intro", "intro"}} {
		if err := validateTrimStructure(&EditTrimRecipe{Targets: targets, Items: []EditTrimItem{{VideoID: v.ID}}}); VideoEditErrorCode(err) != "recipe_invalid" {
			t.Fatal(targets)
		}
	}
	p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) {
		r.TrimIntro.Targets = []string{"intro", "outro"}
		r.TrimIntro.Items[0] = EditTrimItem{VideoID: v.ID, RemoveStartMS: -42, Confirmed: true, Cuts: []EditCut{manual}}
	})
	item := p.Recipe.TrimIntro.Items[0]
	if item.Confirmed || item.RemoveStartMS != 0 || len(item.Cuts) != 2 || item.Cuts[1].Kind != "outro" {
		t.Fatal(item)
	}
	if _, err := s.AnalyzeProject(ctx, EditAnalyzeRequest{ProjectID: p.ID, ExpectedRevision: p.Revision}); VideoEditErrorCode(err) != "analysis_not_applicable" {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		cuts     []EditCut
		code     string
		duration int64
	}{
		{item.Cuts, "unresolved_cut", 0},
		{[]EditCut{manual, {Kind: "outro", Status: "manual", StartMS: 3000, EndMS: 6000}}, "", 5000},
		{[]EditCut{{Kind: "intro", Status: "manual", EndMS: 10000}, {Kind: "outro", Status: "skipped"}}, "range_invalid", 0},
		{[]EditCut{{Kind: "intro", Status: "manual", EndMS: 10001}, {Kind: "outro", Status: "skipped"}}, "range_invalid", 0},
		{[]EditCut{{Kind: "outro", Status: "skipped"}, {Kind: "intro", Status: "skipped"}}, "nothing_to_export", 0},
	} {
		p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) { r.TrimIntro.Items[0].Cuts = tc.cuts })
		pre, err := s.PreflightProject(ctx, p.ID)
		if err != nil || tc.code != "" && !editIssueCodes(pre.Errors)[tc.code] || tc.code == "" && (!pre.Ready || len(pre.Outputs) != 1 || pre.Outputs[0].DurationMS != tc.duration) {
			t.Fatal(tc, pre, err)
		}
	}
}

func TestVideoEditStudioSeasonAnalysis(t *testing.T) {
	s, m := newFakeEditService(t)
	ctx := context.Background()
	dir := studioScanDir(t)
	var ids []uint
	for i := 0; i < 4; i++ {
		v := m.addFakeSource(t, dir, fmt.Sprintf("%d.mkv", i), 1500000)
		ids = append(ids, v.ID)
		if i == 0 {
			sz, mod, err := editFileFingerprint(v.Path)
			if err != nil {
				t.Fatal(err)
			}
			chapters := `[{"title":"OP","start_ms":5000,"end_ms":50000}]`
			if err := database.DB.Create(&models.VideoTechnicalMetadata{VideoID: v.ID, SuccessfulSourceSize: &sz, SuccessfulSourceModTimeNS: &mod, ChaptersJSON: &chapters}).Error; err != nil {
				t.Fatal(err)
			}
		}
	}
	r, err := s.OpenProject(ctx, "trim_intro", ids)
	if err != nil {
		t.Fatal(err)
	}
	manual := EditCut{Kind: "intro", Status: "manual", StartMS: 10, EndMS: 4000}
	skipped := EditCut{Kind: "outro", Status: "skipped"}
	p := mustUpdateRecipe(t, s, r.Project, func(r *EditRecipe) { r.TrimIntro.Items[1].Cuts = []EditCut{manual, skipped} })
	fakeEditAnalysisReaders(s)
	reads := map[string]int{}
	s.readHashes = func(ctx context.Context, bin, path string, start, dur, step int64, progress func(float64)) (editalign.Sequence, error) {
		reads[fmt.Sprint(path, start)]++
		if filepath.Base(path) == "3.mkv" {
			return editalign.Sequence{}, errors.New("bad file")
		}
		return editalign.Sequence{StepMS: step}, nil
	}
	s.detectIntros = func(ctx context.Context, src []editalign.Source, _ editalign.IntroOptions) ([]editalign.IntroResult, error) {
		if len(src) != 3 {
			return nil, fmt.Errorf("expected 3 readable sources, got %d", len(src))
		}
		start := src[0].Hashes.StartMS
		var out []editalign.IntroResult
		for _, v := range src {
			out = append(out, editalign.IntroResult{SourceID: v.ID, StartMS: start, EndMS: start + 12000, Status: editalign.IntroDetected, MatchedWith: 2})
		}
		return out, nil
	}
	if _, err := s.AnalyzeProject(ctx, EditAnalyzeRequest{ProjectID: p.ID, ExpectedRevision: p.Revision}); err != nil {
		t.Fatal(err)
	}
	done := waitEditAnalysis(t, s, p.ID)
	s.analysis.Wait()
	cuts := done.Recipe.TrimIntro.Items
	if len(done.Analysis.Cuts) != 8 || done.Analysis.Cuts[0].Source != "chapter" || cuts[0].Cuts[0].StartMS != 5000 || !slices.Equal(cuts[1].Cuts, []EditCut{manual, skipped}) || cuts[2].Cuts[1].StartMS != 1200000 || cuts[3].Cuts[0].Status != "unreadable" || cuts[3].Cuts[1].Status != "unreadable" {
		t.Fatal(cuts, done.Analysis.Cuts)
	}
	for path, n := range reads {
		if n != 1 {
			t.Fatal(path, n)
		}
	}
	entered := make(chan struct{})
	s.readHashes = func(ctx context.Context, bin, path string, start, dur, step int64, progress func(float64)) (editalign.Sequence, error) {
		close(entered)
		<-ctx.Done()
		return editalign.Sequence{}, ctx.Err()
	}
	if _, err := s.AnalyzeProject(ctx, EditAnalyzeRequest{ProjectID: p.ID, ExpectedRevision: done.Revision}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-entered:
	case <-time.After(5 * time.Second):
		t.Fatal("analysis did not start")
	}
	if _, err := s.UpdateRecipe(ctx, EditRecipeUpdateRequest{ProjectID: p.ID, ExpectedRevision: done.Revision, Recipe: done.Recipe}); VideoEditErrorCode(err) != "edit_project_conflict" {
		t.Fatal(err)
	}
	if err := s.CancelAnalysis(ctx, p.ID); err != nil {
		t.Fatal(err)
	}
	after, err := s.GetProject(ctx, p.ID)
	if err != nil || after.Revision != done.Revision || !reflect.DeepEqual(after.Recipe, done.Recipe) || after.Analysis.Status != "cancelled" {
		t.Fatal(after, err)
	}
}

func TestVideoEditStudioSeasonEndToEnd(t *testing.T) {
	ffmpeg, ffprobe := requireEditFFmpeg(t)
	s := newRealEditService(t)
	ctx := context.Background()
	dir := studioScanDir(t)
	master := makeAnalysisMaster(t, ffmpeg, dir, 144)
	var ids []uint
	var originals []os.FileInfo
	var paths []string
	for i := int64(0); i < 4; i++ {
		start := 24000 + i*30000
		lead, tail := 3000+1000*i, 4000+i*1000
		spans := []analysisSpan{{fromMS: start, toMS: start + lead}, {fromMS: 0, toMS: 12000}, {fromMS: start + lead, toMS: start + 30000 - tail}}
		if i != 3 {
			spans = append(spans, analysisSpan{fromMS: 12000, toMS: 24000})
		}
		spans = append(spans, analysisSpan{fromMS: start + 30000 - tail, toMS: start + 30000})
		path := makeAnalysisCut(t, ffmpeg, dir, master, fmt.Sprintf("Season%d", i), "320:180", spans)
		info, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		originals = append(originals, info)
		paths = append(paths, path)
		ids = append(ids, insertEditVideo(t, path).ID)
	}
	r, err := s.OpenProject(ctx, "trim_intro", ids)
	if err != nil {
		t.Fatal(err)
	}
	p := r.Project
	if _, err := s.AnalyzeProject(ctx, EditAnalyzeRequest{ProjectID: p.ID, ExpectedRevision: p.Revision}); err != nil {
		t.Fatal(err)
	}
	p = waitEditAnalysis(t, s, p.ID)
	for i, item := range p.Recipe.TrimIntro.Items {
		for j, cut := range item.Cuts {
			if i == 3 && j == 1 {
				if cut.Status != "undetected" {
					t.Fatal(cut)
				}
				continue
			}
			if cut.Status != "detected" {
				t.Fatalf("episode %d: %+v", i, item)
			}
			start := []int64{3000 + 1000*int64(i), 38000 - 1000*int64(i)}[j]
			requireWithin(t, cut.Kind, cut.StartMS, start, 120)
			requireWithin(t, cut.Kind, cut.EndMS, start+12000, 120)
		}
	}
	pre, err := s.PreflightProject(ctx, p.ID)
	if err != nil || pre.Ready || len(pre.Errors) != 1 || pre.Errors[0].Key != "unresolved_cut:4:outro" {
		t.Fatal(pre, err)
	}
	p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) { r.TrimIntro.Items[3].Cuts[1].Status = "skipped" })
	queueAllAcknowledged(t, s, p.ID)
	done := waitEditProject(t, s, p.ID, 3*time.Minute, "completed", "partial", "failed")
	if done.Status != "completed" || len(done.Items) != 4 {
		t.Fatal(done.Items)
	}
	for i, path := range paths {
		_, out := outputPathOf(t, done, i+1)
		suffix := " (去片头片尾).mp4"
		if i == 3 {
			suffix = " (去片头).mp4"
		}
		if !strings.HasSuffix(out, suffix) {
			t.Error(out)
		}
		requireWithin(t, "output", probeOutputFile(t, ffprobe, out).durationMS, 30000, 240)
		for _, sec := range []float64{10, 28} {
			shift := 12.0
			if i < 3 && sec == 28 {
				shift = 24
			}
			if diff := meanAbsDiff(grayFrame(t, ffmpeg, out, sec), grayFrame(t, ffmpeg, path, sec+shift)); diff > 10 {
				t.Errorf("episode %d at %v: frame diff %f", i, sec, diff)
			}
		}
		info, err := os.Stat(path)
		if err != nil || info.Size() != originals[i].Size() || !info.ModTime().Equal(originals[i].ModTime()) {
			t.Fatal(path, err)
		}
	}
}

func TestVideoEditStudioLegacyAnalyzeExport(t *testing.T) {
	s, m := newFakeEditService(t)
	fakeEditAnalysisReaders(s)
	dir := t.TempDir()
	a, b := m.addFakeSource(t, dir, "legacy.mkv", 30000), m.addFakeSource(t, dir, "other.mkv", 30000)
	p := mustEditProject(t, s, "trim_intro", a.ID, b.ID)
	s.detectIntros = func(context.Context, []editalign.Source, editalign.IntroOptions) ([]editalign.IntroResult, error) {
		return []editalign.IntroResult{{SourceID: a.ID, Status: editalign.IntroDetected, StartMS: 2000, EndMS: 14000}}, nil
	}
	if _, err := s.AnalyzeProject(context.Background(), EditAnalyzeRequest{ProjectID: p.ID, ExpectedRevision: p.Revision}); err != nil {
		t.Fatal(err)
	}
	p = waitEditAnalysis(t, s, p.ID)
	trim := p.Recipe.TrimIntro
	if len(trim.Targets) != 0 || len(trim.Items[0].Cuts) != 0 || trim.Items[0].RemoveStartMS != 2000 || trim.Items[0].RemoveEndMS != 14000 || trim.Items[0].Confirmed {
		t.Fatal(trim)
	}
	p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) { r.TrimIntro.Items = r.TrimIntro.Items[:1]; r.TrimIntro.Items[0].Confirmed = true })
	q := queueAllAcknowledged(t, s, p.ID)
	done := waitEditProject(t, s, p.ID, 10*time.Second, "completed", "failed")
	if done.Status != "completed" || done.Items[0].OutputName != "legacy (去片头).mkv" || q.Preflight.Outputs[0].DurationMS != 18000 {
		t.Fatal(done.Items)
	}
}

func TestVideoEditStudioSourceLimits(t *testing.T) {
	s, _ := newFakeEditService(t)
	videos := make([]models.Video, 500)
	dir := t.TempDir()
	for i := range videos {
		name := fmt.Sprintf("clip%d.mp4", i+1)
		videos[i] = models.Video{Name: name, Path: filepath.Join(dir, name), Directory: dir}
	}
	if err := database.DB.CreateInBatches(&videos, 50).Error; err != nil {
		t.Fatal(err)
	}
	ids := make([]uint, len(videos))
	for i, v := range videos {
		ids[i] = v.ID
	}
	for _, tc := range []struct {
		kind  string
		count int
	}{{"merge", 500}, {"trim_intro", 200}} {
		r, err := s.OpenProject(context.Background(), tc.kind, ids[:tc.count])
		if err != nil || !r.Created || len(r.Project.Recipe.VideoIDs()) != tc.count {
			t.Fatal(tc, err)
		}
	}
}

func TestVideoEditStudioChapterAndOffline(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	dir := studioScanDir(t)
	meta, path := filepath.Join(dir, "chapters.txt"), filepath.Join(dir, "chapter.mkv")
	writeEditTestFile(t, meta, ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=1000\ntitle=Opening Credits\n")
	runAnalysisFFmpeg(t, ffmpeg, "-f", "lavfi", "-i", "testsrc2=s=160x90:r=25:d=6", "-i", meta, "-map_chapters", "1", "-c:v", "libx264", "-threads", "2", path)
	a := insertEditVideo(t, path)
	b := models.Video{Name: "offline.mkv", Path: filepath.Join(dir, "offline.mkv"), Directory: dir}
	if err := database.DB.Create(&b).Error; err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	r, err := s.OpenProject(ctx, "trim_intro", []uint{a.ID, b.ID})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.AnalyzeProject(ctx, EditAnalyzeRequest{ProjectID: r.Project.ID, ExpectedRevision: 1}); err != nil {
		t.Fatal(err)
	}
	done := waitEditAnalysis(t, s, r.Project.ID)
	items := done.Recipe.TrimIntro.Items
	if done.Analysis.Cuts[0].Source != "chapter" || items[0].Cuts[0].EndMS != 1000 || items[0].Cuts[1].Status != "undetected" || items[1].Cuts[0].Status != "unreadable" {
		t.Fatal(done.Analysis)
	}
	p := mustUpdateRecipe(t, s, done, func(r *EditRecipe) {
		r.TrimIntro.Targets = []string{"outro"}
		r.TrimIntro.Items[1].Cuts = []EditCut{{Kind: "outro", Status: "skipped"}}
		r.TrimIntro.Items[0].Cuts = []EditCut{{Kind: "outro", Status: "manual", StartMS: 1000, EndMS: 5999}}
	})
	pre, err := s.PreflightProject(ctx, p.ID)
	if err != nil || !editIssueCodes(pre.Errors)["range_invalid"] || len(pre.Sources) != 1 {
		t.Fatal(pre, err)
	}
	p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) { r.TrimIntro.Items[0].Cuts[0].EndMS = 5000 })
	pre, err = s.PreflightProject(ctx, p.ID)
	if err != nil || !pre.Ready || len(pre.Outputs) != 1 || pre.Outputs[0].PlannedName != "chapter (去片尾).mkv" {
		t.Fatal(pre, err)
	}
}

func TestVideoEditStudioOpenIgnoresLegacy(t *testing.T) {
	s, m := newFakeEditService(t)
	ctx := context.Background()
	dir := t.TempDir()
	a, b := m.addFakeSource(t, dir, "a.mp4", 5000), m.addFakeSource(t, dir, "b.mp4", 5000)
	legacy := mustEditProject(t, s, "trim_intro", a.ID, b.ID)
	legacy = mustUpdateRecipe(t, s, legacy, func(r *EditRecipe) { r.TrimIntro.Items[0].RemoveEndMS = 2200 })
	ids := []uint{b.ID, a.ID}
	opened, err := s.OpenProject(ctx, "trim_intro", ids)
	if err != nil || !opened.Created || opened.Project.ID == legacy.ID || len(opened.Project.Recipe.TrimIntro.Targets) == 0 {
		t.Fatalf("legacy draft reused: %+v %v", opened, err)
	}
	if _, err := s.DuplicateProject(ctx, legacy.ID); err != nil {
		t.Fatal(err)
	}
	again, err := s.OpenProject(ctx, "trim_intro", ids)
	if err != nil || again.Created || again.Project.ID != opened.Project.ID {
		t.Fatal(again, err)
	}
	saved, err := s.GetProject(ctx, legacy.ID)
	if err != nil || !reflect.DeepEqual(saved.Recipe, legacy.Recipe) || saved.Revision != legacy.Revision {
		t.Fatal(saved, err)
	}
}

func TestVideoEditStudioSeasonProgress(t *testing.T) {
	s, m := newFakeEditService(t)
	ctx := context.Background()
	dir := studioScanDir(t)
	var ids []uint
	for i := 0; i < 12; i++ {
		ids = append(ids, m.addFakeSource(t, dir, fmt.Sprintf("ep%d.mp4", i), 120000).ID)
	}
	opened, err := s.OpenProject(ctx, "trim_intro", ids)
	if err != nil {
		t.Fatal(err)
	}
	var progress, midpoints, refining []float64
	s.SetEventEmitter(func(e VideoEditStateEvent) {
		if e.Status == "analyzing" {
			progress = append(progress, e.Progress)
		}
	})
	s.readHashes = func(ctx context.Context, bin, path string, start, dur, step int64, report func(float64)) (editalign.Sequence, error) {
		before := s.MemoryStatus().AnalysisProgress
		if report != nil {
			report(.5)
		}
		mid := s.MemoryStatus().AnalysisProgress
		if mid <= before {
			return editalign.Sequence{}, fmt.Errorf("no progress within %s", filepath.Base(path))
		}
		midpoints = append(midpoints, mid)
		// 短文件可能未读满窗口，完成时仍应推进到下一集。
		return editalign.Sequence{StepMS: step}, nil
	}
	s.detectIntros = func(context.Context, []editalign.Source, editalign.IntroOptions) ([]editalign.IntroResult, error) {
		refining = append(refining, s.MemoryStatus().AnalysisProgress)
		return nil, nil
	}
	if _, err := s.AnalyzeProject(ctx, EditAnalyzeRequest{ProjectID: opened.Project.ID, ExpectedRevision: 1}); err != nil {
		t.Fatal(err)
	}
	waitEditAnalysis(t, s, opened.Project.ID)
	s.analysis.Wait()
	if len(midpoints) != 24 || len(refining) != 2 || !slices.IsSorted(progress) || progress[0] != 0 || progress[len(progress)-1] != 1 {
		t.Fatalf("progress %v, midpoints %v, refining %v", progress, midpoints, refining)
	}
	for k, p := range refining {
		if p <= midpoints[k*12+11] || p >= float64(k+1)/2 {
			t.Fatalf("no refinement budget: %v", refining)
		}
	}
}

func TestVideoEditStudioOpenSeasonNaturalOrder(t *testing.T) {
	s, m := newFakeEditService(t)
	ctx := context.Background()
	dir := t.TempDir()
	ten := m.addFakeSource(t, dir, "第10集.mp4", 90000)
	two := m.addFakeSource(t, dir, "第2集.mp4", 90000)
	one := m.addFakeSource(t, dir, "第1集.mp4", 90000)
	opened, err := s.OpenProject(ctx, "trim_intro", []uint{ten.ID, two.ID, one.ID})
	if err != nil {
		t.Fatal(err)
	}
	p := opened.Project
	if !opened.Created || !slices.Equal(p.Recipe.VideoIDs(), []uint{one.ID, two.ID, ten.ID}) || p.Title != "去片头：第1集 等 3 个" {
		t.Errorf("created=%t, ids=%v, title=%q", opened.Created, p.Recipe.VideoIDs(), p.Title)
	}
	// 保存用户调整过的顺序，重开时不能再次排序。
	p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) { slices.Reverse(r.TrimIntro.Items) })
	reopened, err := s.OpenProject(ctx, "trim_intro", []uint{two.ID, one.ID, ten.ID})
	if err != nil {
		t.Fatal(err)
	}
	if reopened.Created || reopened.Project.ID != p.ID || !slices.Equal(reopened.Project.Recipe.VideoIDs(), p.Recipe.VideoIDs()) || reopened.Project.Title != p.Title {
		t.Fatalf("draft changed on reopen: %+v", reopened.Project)
	}
}

func TestVideoEditStudioListHDTitles(t *testing.T) {
	s, _ := newFakeEditService(t)
	root := studioScanDir(t)
	ctx := context.Background()
	// 列表只查库，即使测试文件不存在也能显示片名。
	videos := []models.Video{
		{Name: "长版.mp4"}, {Name: "first.mp4", DisplayTitle: "  蓝光修复版  "}, {Name: "导演剪辑版.1080p.mkv"},
		{Name: "hidden.mp4", Directory: t.TempDir()}, {Name: "stale.mp4", IsStale: true}, {Name: "excluded.mp4"},
	}
	for i := range videos {
		v := &videos[i]
		if v.Directory == "" {
			v.Directory = root
		}
		v.Path = filepath.Join(v.Directory, v.Name)
	}
	if err := database.DB.Create(&videos).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("scan_exclude_paths", videos[5].Path).Error; err != nil {
		t.Fatal(err)
	}
	long := videos[0].ID
	var projects []uint
	for _, v := range videos[1:] {
		p := mustEditProject(t, s, "hd_replace", long, v.ID)
		projects = append(projects, p.ID)
	}
	crop := mustEditProject(t, s, "crop", long)
	var queries int
	count := func(*gorm.DB) { queries++ }
	const hook = "test:edit_hd_titles"
	if err := database.DB.Callback().Query().After("gorm:query").Register(hook, count); err != nil {
		t.Fatal(err)
	}
	defer database.DB.Callback().Query().Remove(hook)
	if err := database.DB.Callback().Row().After("gorm:row").Register(hook, count); err != nil {
		t.Fatal(err)
	}
	defer database.DB.Callback().Row().Remove(hook)
	first, err := s.ListProjects(ctx, 1)
	if err != nil || len(first) != 1 || first[0].ID != crop.ID || queries != 2 {
		t.Fatalf("non-HD page: %+v queries=%d err=%v", first, queries, err)
	}
	queries = 0
	single, err := s.ListProjectsBefore(ctx, projects[1], 1)
	if err != nil || len(single) != 1 || single[0].HDTitle != "蓝光修复版" {
		t.Fatalf("single HD: %+v err=%v", single, err)
	}
	singleQueries := queries
	queries = 0
	page, err := s.ListProjectsBefore(ctx, crop.ID, 50)
	if err != nil || len(page) != 5 || queries != singleQueries {
		t.Fatalf("HD page: rows=%d queries=%d singleQueries=%d err=%v", len(page), queries, singleQueries, err)
	}
	for i, want := range []string{"蓝光修复版", "导演剪辑版.1080p", "", "", ""} {
		row := page[len(page)-1-i]
		if row.ID != projects[i] || row.Title != "高清替换：长版" || row.HDTitle != want {
			t.Errorf("project %d: title=%q hd_title=%q, want %q", row.ID, row.Title, row.HDTitle, want)
		}
	}
	if err := database.DB.Delete(&videos[1]).Error; err != nil {
		t.Fatal(err)
	}
	page, err = s.ListProjectsBefore(ctx, projects[2], 2)
	if err != nil || len(page) != 2 || page[0].HDTitle != "导演剪辑版.1080p" || page[1].HDTitle != "" {
		t.Fatalf("deleted HD: %+v %v", page, err)
	}
}

func TestVideoEditUpdateRecipeAutoTitle(t *testing.T) {
	s, m := newFakeEditService(t)
	dir := t.TempDir()
	a := m.addFakeSource(t, dir, "旅行 1.mp4", 4000)
	b := m.addFakeSource(t, dir, "旅行 2.mp4", 4000)
	c := m.addFakeSource(t, dir, "旅行 3.mp4", 4000)
	ctx := context.Background()
	p := mustEditProject(t, s, "merge", a.ID, b.ID)
	copyDraft, err := s.DuplicateProject(ctx, p.ID)
	if err != nil {
		t.Fatal(err)
	}
	batch, err := s.CreateBatchMergeProjects(ctx, BatchMergeProjectCreateRequest{Groups: []BatchMergeGroupSpec{{Title: "Trip 横屏 SDR · 1280×720 · 25 帧/秒", VideoIDs: []uint{a.ID, b.ID}}}})
	if err != nil {
		t.Fatal(err)
	}
	save := func(view *EditProjectView, title, want string, ids ...uint) *EditProjectView {
		t.Helper()
		recipe := view.Recipe
		recipe.Merge.Sources = nil
		for _, id := range ids {
			recipe.Merge.Sources = append(recipe.Merge.Sources, EditMergeSource{VideoID: id})
		}
		updated, err := s.UpdateRecipe(ctx, EditRecipeUpdateRequest{ProjectID: view.ID, ExpectedRevision: view.Revision, Recipe: recipe, Title: title})
		if err != nil {
			t.Fatal(err)
		}
		if updated.Title != want || updated.Revision != view.Revision+1 || !slices.Equal(updated.Recipe.VideoIDs(), ids) {
			t.Errorf("title=%q, want %q, revision=%d, sources=%v", updated.Title, want, updated.Revision, updated.Recipe.VideoIDs())
		}
		return updated
	}
	// 原生保存会回传当前标题，旧界面传空串。
	p = save(p, p.Title, "合并：旅行 1 等 3 个", a.ID, b.ID, c.ID)
	if _, err := s.UpdateRecipe(ctx, EditRecipeUpdateRequest{ProjectID: p.ID, ExpectedRevision: 1, Recipe: copyDraft.Recipe, Title: "过期改名"}); VideoEditErrorCode(err) != "edit_project_conflict" {
		t.Fatalf("stale revision: %v", err)
	}
	p = save(p, "", "合并：旅行 2 等 3 个", b.ID, c.ID, a.ID)
	p = save(p, p.Title, "合并：旅行 3 等 2 个", c.ID, a.ID)
	t.Run("unchanged", func(t *testing.T) {
		reads := 0
		const hook = "test:edit_title_reads"
		if err := database.DB.Callback().Query().After("gorm:query").Register(hook, func(tx *gorm.DB) {
			if tx.Statement.Table == "videos" {
				reads++
			}
		}); err != nil {
			t.Fatal(err)
		}
		defer database.DB.Callback().Query().Remove(hook)
		for range 2 {
			p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) { r.Merge.WriteChapters = !r.Merge.WriteChapters })
			if p.Title != "合并：旅行 3 等 2 个" {
				t.Error(p.Title)
			}
		}
		if reads != 2 {
			t.Errorf("unchanged sources: %d video queries for two saves, want 2", reads)
		}
	})
	p = save(p, "我的旅行", "我的旅行", a.ID, c.ID)
	save(p, "", "我的旅行", b.ID, a.ID, c.ID)
	save(copyDraft, "", "合并：旅行 1 等 2 个（副本）", b.ID, a.ID, c.ID)
	save(&batch[0], "", batch[0].Title, b.ID, a.ID, c.ID)
	stale := mustEditProject(t, s, "merge", a.ID, b.ID)
	stale = save(stale, "合并：旅行 1 等 5 个", "合并：旅行 1 等 5 个", a.ID, b.ID)
	save(stale, "", stale.Title, b.ID, c.ID)

	// 已被删除的旧首项无法核对标题，不应阻止用户把它移出草稿。
	missing := mustEditProject(t, s, "merge", a.ID, b.ID, c.ID)
	if err := database.DB.Delete(&a).Error; err != nil {
		t.Fatal(err)
	}
	save(missing, "", missing.Title, b.ID, c.ID)
}

func TestVideoEditStudioSeasonTitleAfterRemoval(t *testing.T) {
	s, m := newFakeEditService(t)
	dir := t.TempDir()
	a := m.addFakeSource(t, dir, "第1集.mp4", 4000)
	b := m.addFakeSource(t, dir, "第2集.mp4", 4000)
	opened, err := s.OpenProject(context.Background(), "trim_intro", []uint{b.ID, a.ID})
	if err != nil {
		t.Fatal(err)
	}
	p := mustUpdateRecipe(t, s, opened.Project, func(r *EditRecipe) { r.TrimIntro.Targets = []string{"outro"} })
	if p.Title != "去片头：第1集 等 2 个" {
		t.Fatal(p.Title)
	}
	p = mustUpdateRecipe(t, s, p, func(r *EditRecipe) { r.TrimIntro.Items = r.TrimIntro.Items[1:] })
	if p.Title != "去片头：第2集 等 1 个" {
		t.Fatal(p.Title)
	}
}
