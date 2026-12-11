package services

import (
	"bytes"
	"context"
	"fmt"
	"image"
	"image/png"
	"math/rand/v2"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"sync/atomic"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

type fakePerceptualFrameRunner struct {
	frames [][]byte
	calls  int
}

type blockingPerceptualFrameRunner struct {
	started chan struct{}
	release chan struct{}
}

func (runner *blockingPerceptualFrameRunner) Frames(ctx context.Context, _ string, _ float64, _ videoContentCropRect) ([3]perceptualFrame, error) {
	select {
	case <-runner.started:
	default:
		close(runner.started)
	}
	<-ctx.Done()
	<-runner.release
	return [3]perceptualFrame{}, ctx.Err()
}

func (runner *fakePerceptualFrameRunner) Frames(_ context.Context, _ string, _ float64, _ videoContentCropRect) ([3]perceptualFrame, error) {
	var frames [3]perceptualFrame
	for i := range frames {
		gray := runner.frames[runner.calls%len(runner.frames)]
		frames[i] = perceptualFrame{Gray: gray, Width: 8, Height: 9}
		runner.calls++
	}
	return frames, nil
}

func gradientPerceptualFrame(reverse bool) []byte {
	frame := make([]byte, 72)
	for row := 0; row < 9; row++ {
		for column := 0; column < 8; column++ {
			value := row * 20
			if reverse {
				value = (8 - row) * 20
			}
			frame[row*8+column] = byte(value)
		}
	}
	return frame
}

func TestDifferenceHashAndDistance(t *testing.T) {
	increasing, err := perceptualDifferenceHash(gradientPerceptualFrame(false))
	if err != nil {
		t.Fatal(err)
	}
	decreasing, err := perceptualDifferenceHash(gradientPerceptualFrame(true))
	if err != nil {
		t.Fatal(err)
	}
	distance, err := perceptualHashDistance(increasing, decreasing)
	if err != nil {
		t.Fatal(err)
	}
	if distance != 64 {
		t.Fatalf("opposite gradients distance=%d", distance)
	}
	if perceptualRowsMatchUint64([3]uint64{}, [3]uint64{}) {
		t.Fatal("flat frames must not provide perceptual evidence")
	}
}

func TestPerceptualHashRealTranscodeFixture(t *testing.T) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg unavailable")
	}
	root := t.TempDir()
	source := filepath.Join(root, "source.avi")
	transcode := filepath.Join(root, "transcode.mp4")
	unrelated := filepath.Join(root, "unrelated.avi")
	run := func(args ...string) {
		t.Helper()
		command := exec.Command(ffmpeg, args...)
		if output, err := command.CombinedOutput(); err != nil {
			t.Fatalf("ffmpeg %v: %v\n%s", args, err, output)
		}
	}
	run("-v", "error", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=8", "-t", "6", "-c:v", "mpeg4", "-q:v", "3", source)
	run("-v", "error", "-i", source, "-vf", "scale=320:180", "-c:v", "mpeg4", "-q:v", "8", transcode)
	run("-v", "error", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=8", "-t", "6", "-c:v", "mpeg4", "-q:v", "3", unrelated)

	setupVideoServiceTestDB(t)
	service := NewPerceptualHashService()
	rowFor := func(path string) models.VideoPerceptualHash {
		t.Helper()
		video := models.Video{Name: filepath.Base(path), Path: path, Directory: root, Duration: 6}
		if err := database.DB.Create(&video).Error; err != nil {
			t.Fatal(err)
		}
		if err := service.Refresh(context.Background(), video); err != nil {
			t.Fatal(err)
		}
		var row models.VideoPerceptualHash
		if err := database.DB.First(&row, "video_id = ?", video.ID).Error; err != nil {
			t.Fatal(err)
		}
		if !perceptualHashRowComplete(row) {
			t.Fatalf("incomplete versioned row: %+v", row)
		}
		for _, hash := range []string{row.CenterHashEarly, row.CenterHashMiddle, row.CenterHashLate, row.PortraitHashEarly, row.PortraitHashMiddle, row.PortraitHashLate} {
			if _, ok := parsePerceptualHashUint64(hash); !ok {
				t.Fatalf("missing crop hash in %+v", row)
			}
		}
		return row
	}
	sourceHash, transcodeHash, unrelatedHash := rowFor(source), rowFor(transcode), rowFor(unrelated)
	if !perceptualRowsMatch(sourceHash, transcodeHash) {
		t.Fatalf("real transcode did not match: source=%+v transcode=%+v", sourceHash, transcodeHash)
	}
	if perceptualRowsMatch(sourceHash, unrelatedHash) {
		t.Fatalf("unrelated fixture matched: source=%+v unrelated=%+v", sourceHash, unrelatedHash)
	}
}

func TestPerceptualHashFrameRetriesAtOriginalTimestamp(t *testing.T) {
	bin := t.TempDir()
	script := `#!/bin/sh
case "$5 $6 $7 $8 $9 ${10}" in
    "-ss 15.500 -i sample.mp4 -ss 5.000"|"-i sample.mp4 -ss 0.850 -map 0:V:0")
        cat "$PERCEPTUAL_TEST_PNG"
        ;;
esac
`
	ffmpeg := filepath.Join(bin, "ffmpeg")
	if err := os.WriteFile(ffmpeg, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	var gray bytes.Buffer
	if err := png.Encode(&gray, image.NewGray(image.Rect(0, 0, 8, 9))); err != nil {
		t.Fatal(err)
	}
	framePath := filepath.Join(bin, "frame.png")
	if err := os.WriteFile(framePath, gray.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PERCEPTUAL_TEST_PNG", framePath)
	for _, second := range []float64{20.5, 0.85} {
		if frame, err := extractPerceptualFrame(context.Background(), ffmpeg, "sample.mp4", "format=gray", second); err != nil || frame.Width != 8 || frame.Height != 9 || len(frame.Gray) != 72 {
			t.Fatalf("seek to %.3fs: got %dx%d with %d bytes, %v", second, frame.Width, frame.Height, len(frame.Gray), err)
		}
	}
	if _, err := extractPerceptualFrame(context.Background(), ffmpeg, "sample.mp4", "format=gray", 99); err == nil {
		t.Fatal("expected an error when both attempts returned no frame")
	}
}

func TestPerceptualHashRefreshPersistsAndSourceChangeInvalidates(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	path := filepath.Join(root, "movie.mp4")
	if err := os.WriteFile(path, []byte("first"), 0644); err != nil {
		t.Fatal(err)
	}
	video := models.Video{Name: "movie.mp4", Path: path, Directory: root, Duration: 100}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	runner := &fakePerceptualFrameRunner{frames: [][]byte{gradientPerceptualFrame(false)}}
	service := NewPerceptualHashService()
	service.runner = runner
	if err := service.Refresh(context.Background(), video); err != nil {
		t.Fatal(err)
	}
	if runner.calls != 3 {
		t.Fatalf("frame calls=%d", runner.calls)
	}
	current, err := perceptualHashCurrent(video)
	if err != nil || !current {
		t.Fatalf("fresh hash current=%v err=%v", current, err)
	}
	if err := database.DB.Model(&models.VideoPerceptualHash{}).Where("video_id = ?", video.ID).Update("algorithm_version", 0).Error; err != nil {
		t.Fatal(err)
	}
	if current, err := perceptualHashCurrent(video); err != nil || current {
		t.Fatalf("legacy hash current=%v err=%v", current, err)
	}
	if err := service.Refresh(context.Background(), video); err != nil {
		t.Fatal(err)
	}
	if current, err := perceptualHashCurrent(video); err != nil || !current {
		t.Fatalf("upgraded hash current=%v err=%v", current, err)
	}
	if err := os.WriteFile(path, []byte("changed-source"), 0644); err != nil {
		t.Fatal(err)
	}
	current, err = perceptualHashCurrent(video)
	if err != nil || current {
		t.Fatalf("changed source current=%v err=%v", current, err)
	}
}

func TestPerceptualHashBackfillDistinguishesReuseFromScopeChanges(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	reused := seedScopedBackfillVideo(t, filepath.Join(root, "cached.mp4"), false)
	seedScopedBackfillVideo(t, filepath.Join(root, "new.mp4"), false)
	removed := seedScopedBackfillVideo(t, filepath.Join(root, "removed.mp4"), false)
	runner := &fakePerceptualFrameRunner{frames: [][]byte{gradientPerceptualFrame(false)}}
	service := NewPerceptualHashService()
	service.runner = runner
	defer service.StopAndWait()
	if err := service.Refresh(context.Background(), reused); err != nil {
		t.Fatal(err)
	}
	changed := false
	var scopeErr error
	service.SetEventEmitter(func(status PerceptualHashStatus) {
		if status.CurrentVideoID == removed.ID && !changed {
			changed = true
			scopeErr = database.DB.Model(&removed).Update("is_stale", true).Error
		}
	})
	if _, err := service.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	status := waitForPerceptualHashStatus(t, service, func(s PerceptualHashStatus) bool { return !s.Running })
	service.StopAndWait()
	if scopeErr != nil {
		t.Fatal(scopeErr)
	}
	if status.Total != 3 || status.Processed != 3 || status.Succeeded != 1 || status.Reused != 1 || status.OutOfScope != 1 || status.Skipped != 2 || status.Failed != 0 {
		t.Fatalf("unexpected status: %+v", status)
	}
	if runner.calls != 6 {
		t.Fatalf("cached and out-of-scope videos must not be decoded again; calls=%d", runner.calls)
	}
}

func TestPerceptualHashStopRejectsConcurrentStartAndDoesNotPersistCancellation(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	path := filepath.Join(root, "movie.mp4")
	if err := os.WriteFile(path, []byte("source"), 0644); err != nil {
		t.Fatal(err)
	}
	video := models.Video{Name: "movie.mp4", Path: path, Directory: root, Duration: 100}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	runner := &blockingPerceptualFrameRunner{started: make(chan struct{}), release: make(chan struct{})}
	service := NewPerceptualHashService()
	service.runner = runner
	if _, err := service.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	<-runner.started
	stopped := make(chan struct{})
	go func() {
		service.StopAndWait()
		close(stopped)
	}()
	for service.Status().Running {
		service.mu.Lock()
		stopping := service.stopping
		service.mu.Unlock()
		if stopping {
			break
		}
		time.Sleep(time.Millisecond)
	}
	if _, err := service.Start(context.Background()); err == nil {
		t.Fatal("start must be rejected while StopAndWait is active")
	}
	close(runner.release)
	<-stopped
	var count int64
	if err := database.DB.Model(&models.VideoPerceptualHash{}).Where("video_id = ?", video.ID).Count(&count).Error; err != nil {
		t.Fatal(err)
	}
	if count != 0 {
		t.Fatalf("cancelled extraction persisted %d failure rows", count)
	}
}

func TestCleanupCoverageIncludesOnlyCurrentNearDuplicateHashes(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	mockFFProbe(t, root)
	makeVideo := func(name, content string) models.Video {
		path := filepath.Join(root, name)
		if err := os.WriteFile(path, []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
		video := models.Video{Name: name, Path: path, Directory: root, Size: int64(len(content)), Duration: 12, Width: 1920, Height: 1080}
		if err := database.DB.Create(&video).Error; err != nil {
			t.Fatal(err)
		}
		return video
	}
	left := makeVideo("left.mp4", "left-content")
	right := makeVideo("right.mp4", "different-right-content")
	unrelated := makeVideo("unrelated.mp4", "unrelated")
	legacy := makeVideo("legacy.mp4", "legacy-content")
	matchingHash := "fc01f800f800f800"
	farHash := "00ff00ff00ff00ff"
	for _, item := range []struct {
		video   models.Video
		hash    string
		version int
	}{{left, matchingHash, 2}, {right, "fc01f800f800f801", 2}, {unrelated, farHash, 2}, {legacy, matchingHash, 0}} {
		info, err := os.Stat(item.video.Path)
		if err != nil {
			t.Fatal(err)
		}
		row := models.VideoPerceptualHash{
			VideoID: item.video.ID, SourceSize: info.Size(), SourceModTimeNS: info.ModTime().UnixNano(),
			AlgorithmVersion: item.version,
			HashEarly:        item.hash, HashMiddle: item.hash, HashLate: item.hash, ComputedAt: time.Now(),
		}
		if err := database.DB.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
	}
	result, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil {
		t.Fatal(err)
	}
	if len(result.NearDuplicateGroups) != 1 {
		t.Fatalf("near duplicate groups=%#v", result.NearDuplicateGroups)
	}
	members := append([]models.Video{result.NearDuplicateGroups[0].Original}, result.NearDuplicateGroups[0].Candidates...)
	ids := map[uint]bool{}
	for _, video := range members {
		ids[video.ID] = true
	}
	if len(ids) != 2 || !ids[left.ID] || !ids[right.ID] {
		t.Fatalf("near duplicate members=%#v", members)
	}
	if result.StaleHashCount != 1 || result.Coverage.PerceptualHash.Done != 3 || result.Coverage.PerceptualHash.Total != 4 {
		t.Fatalf("legacy hash should count as stale and not covered: stale=%d, coverage=%+v", result.StaleHashCount, result.Coverage.PerceptualHash)
	}
}

func TestCleanupNearDuplicateGroupsDoNotApplyTransitiveMatches(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	mockFFProbe(t, root)
	makeVideo := func(name, content, hash string) models.Video {
		path := filepath.Join(root, name)
		if err := os.WriteFile(path, []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
		video := models.Video{Name: name, Path: path, Directory: root, Size: int64(len(content)), Duration: 12, Width: 1920, Height: 1080}
		if err := database.DB.Create(&video).Error; err != nil {
			t.Fatal(err)
		}
		info, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		row := models.VideoPerceptualHash{
			VideoID: video.ID, SourceSize: info.Size(), SourceModTimeNS: info.ModTime().UnixNano(),
			AlgorithmVersion: perceptualHashAlgorithmVersion,
			HashEarly:        hash, HashMiddle: hash, HashLate: hash, ComputedAt: time.Now(),
		}
		if err := database.DB.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
		return video
	}
	first := makeVideo("first.mp4", "a", "fc01f800f800f800")
	middle := makeVideo("middle.mp4", "middle-source", "fc01f800f800f87f")
	last := makeVideo("last.mp4", "last-source-longer", "fc01f800f87ff87f")

	result, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil {
		t.Fatal(err)
	}
	if len(result.NearDuplicateGroups) != 1 {
		t.Fatalf("near duplicate groups=%#v", result.NearDuplicateGroups)
	}
	seenFirstMiddle := false
	for _, group := range result.NearDuplicateGroups {
		members := append([]models.Video{group.Original}, group.Candidates...)
		ids := make(map[uint]bool)
		for _, video := range members {
			ids[video.ID] = true
		}
		if ids[first.ID] && ids[last.ID] {
			t.Fatalf("transitive non-match was placed in one group: %#v", members)
		}
		seenFirstMiddle = seenFirstMiddle || ids[first.ID] && ids[middle.ID]
	}
	if !seenFirstMiddle {
		t.Fatalf("expected a directly matching pair, got %#v", result.NearDuplicateGroups)
	}
}

func TestPerceptualHashVerificationFailureDoesNotExcludePair(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	left := probedFixtureVideo(t, root, "left.mp4", "left-source")
	right := probedFixtureVideo(t, root, "right.mp4", "right-source-longer")
	seedPerceptualHashRow(t, left, "ec24b8a3907f651d")
	seedPerceptualHashRow(t, right, "ec24b8a3907f651d")
	if err := database.DB.Create(&models.VideoSameSourceRelation{
		VideoAID: left.ID, VideoBID: right.ID, VideoAFingerprint: "left", VideoBFingerprint: "right",
		Status: models.VideoSameSourceStatusDetected, Confidence: "high", DetectionVersion: "test",
	}).Error; err != nil {
		t.Fatal(err)
	}
	svc := &CleanupService{nearVerify: func(context.Context, models.Video, models.Video, int64, int64, int64, int64, videoVerifyOptions) (bool, error) {
		return false, context.DeadlineExceeded
	}}
	result, err := svc.AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil || len(result.NearDuplicateGroups) != 0 || len(result.SameSourceGroups) != 1 || result.SkippedClipVerification != 1 {
		t.Fatalf("failed verification must not claim the pair: %+v err=%v", result, err)
	}
}

func TestPerceptualHashVerificationCachesDefinitivePairsAndKeepsOrder(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	first := probedFixtureVideo(t, root, "first.mp4", "first")
	second := probedFixtureVideo(t, root, "second.mp4", "second")
	third := probedFixtureVideo(t, root, "third.mp4", "third")
	const hash = "ec24b8a3907f651d"
	for _, video := range []models.Video{first, second, third} {
		seedPerceptualHashRow(t, video, hash)
	}
	var calls atomic.Int32
	started := make(chan struct{})
	parallel, transient := true, false
	svc := &CleanupService{nearVerify: func(ctx context.Context, left, right models.Video, _, _, _, _ int64, _ videoVerifyOptions) (bool, error) {
		n := calls.Add(1)
		if parallel {
			if n == 1 {
				select {
				case <-started: // Require another verification to run concurrently.
				case <-ctx.Done():
					return false, ctx.Err()
				}
			} else if n == 2 {
				close(started)
			}
		}
		if transient && left.ID == first.ID && right.ID == second.ID {
			return false, os.ErrPermission
		}
		return left.ID != first.ID || right.ID != third.ID, nil
	}}
	run := func() ([]CleanupDuplicateGroup, int) {
		t.Helper()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		groups, _, _, skipped, err := svc.loadCleanupNearDuplicateGroups(ctx, nil, nil, nil)
		if err != nil {
			t.Fatal(err)
		}
		return groups, skipped
	}
	cold, skipped := run()
	if len(cold) != 1 || len(cold[0].Candidates) != 1 || skipped != 0 || calls.Load() != 3 {
		t.Fatalf("cold verification: %+v, calls=%d, skipped=%d", cold, calls.Load(), skipped)
	}
	parallel = false
	calls.Store(0)
	warm, skipped := run()
	if skipped != 0 || calls.Load() != 0 || !reflect.DeepEqual(cold, warm) {
		t.Fatalf("warm verification changed results: %+v, calls=%d, skipped=%d", warm, calls.Load(), skipped)
	}

	mod := time.Unix(1_700_000_000, 0)
	for _, content := range []string{"first", "first resized"} {
		if err := os.WriteFile(first.Path, []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
		if err := os.Chtimes(first.Path, mod, mod); err != nil {
			t.Fatal(err)
		}
		if err := database.DB.Model(&models.VideoPerceptualHash{}).Where("video_id = ?", first.ID).
			Updates(map[string]any{"source_size": len(content), "source_mod_time_ns": mod.UnixNano()}).Error; err != nil {
			t.Fatal(err)
		}
		calls.Store(0)
		transient = true
		_, skipped = run()
		if skipped != 1 || calls.Load() != 2 {
			t.Fatalf("changed source should reverify only its pairs: calls=%d, skipped=%d", calls.Load(), skipped)
		}
		calls.Store(0)
		transient = false
		groups, skipped := run()
		if skipped != 0 || calls.Load() != 1 || !reflect.DeepEqual(cold, groups) {
			t.Fatalf("only the transient error should be retried: calls=%d, skipped=%d, groups=%+v", calls.Load(), skipped, groups)
		}
	}
}

func TestNearDuplicateMIHFindsPairAcross25000Distractors(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	const count = 25002
	videos := make([]models.Video, count)
	for i := range videos {
		name := fmt.Sprintf("%05d.mp4", i)
		videos[i] = models.Video{Name: name, Path: filepath.Join(root, name), Directory: root, Size: 10, Duration: 120}
	}
	if err := database.DB.CreateInBatches(&videos, 200).Error; err != nil {
		t.Fatal(err)
	}

	rows := make([]models.VideoPerceptualHash, count)
	files := make(cleanupFileSnapshots, count)
	present := make(map[uint]struct{}, count)
	rng := rand.New(rand.NewPCG(1, 2))
	// All three frames share the last byte, enough to evict the first video from
	// the legacy buckets. The target pair differs by seven bits per frame.
	distractor := func() string { return fmt.Sprintf("%016x", rng.Uint64()&^0xff) }
	for i, video := range videos {
		rows[i] = models.VideoPerceptualHash{VideoID: video.ID, SourceSize: 10, SourceModTimeNS: 1, ComputedAt: time.Now(), AlgorithmVersion: perceptualHashAlgorithmVersion}
		var early, middle, late string
		switch i {
		case 0:
			early, middle, late = "fc02f800f800f800", "fc02f800f800f800", "fc02f800f800f800"
		case count - 1:
			early, middle, late = "fd03f901f901f900", "fd03f901f901f900", "fd03f901f901f900"
		default:
			early, middle, late = distractor(), distractor(), distractor()
		}
		rows[i].HashEarly, rows[i].HashMiddle, rows[i].HashLate = early, middle, late
		files[video.ID] = cleanupFileSnapshot{path: video.Path, statOK: true, regular: true, size: 10, modTimeNS: 1}
		present[video.ID] = struct{}{}
	}
	if err := database.DB.CreateInBatches(&rows, 200).Error; err != nil {
		t.Fatal(err)
	}

	groups, pairs, stale, _, err := newClipFixtureCleanupService().loadCleanupNearDuplicateGroups(context.Background(), nil, present, files)
	if err != nil {
		t.Fatal(err)
	}
	first, last := videos[0].ID, videos[count-1].ID
	if _, found := pairs[cleanupVideoPairKey(first, last)]; !found || len(pairs) != 1 || stale != 0 {
		t.Fatalf("expected only pair %d/%d after 25,000 distractors: found=%v pairs=%d stale=%d", first, last, found, len(pairs), stale)
	}
	if len(groups) != 1 || groups[0].Original.ID != first || len(groups[0].Candidates) != 1 || groups[0].Candidates[0].ID != last {
		t.Fatalf("unexpected grouping: %d groups for pair %d/%d", len(groups), first, last)
	}
}
