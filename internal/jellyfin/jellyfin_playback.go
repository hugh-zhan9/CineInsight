package jellyfin

import (
	"context"
	"errors"
	"fmt"
	"gorm.io/gorm"
	"log"
	"math"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func jellyfinSubtitlePath(video models.Video) string {
	return strings.TrimSuffix(video.Path, filepath.Ext(video.Path)) + ".srt"
}

// Container aliases describe the same original bytes, not another output format.
// Keep this list narrow; e.g. MPEG-TS is not MPEG-PS, and FLV is not F4V.
func jellyfinContainerFamily(ext string) (container, contentType string) {
	switch ext {
	case "avi", "divx":
		return "avi", "video/x-msvideo"
	case "asf", "wmv":
		return "asf", "video/x-ms-asf"
	case "mpg", "mpeg":
		return "mpeg", "video/mpeg"
	case "mov", "qt":
		return "mov", "video/quicktime"
	}
	return "", ""
}

func jellyfinFileContainer(path string) string {
	return strings.TrimPrefix(strings.ToLower(filepath.Ext(path)), ".")
}

func jellyfinOriginalContentType(path string) string {
	ext := jellyfinFileContainer(path)
	switch ext {
	case "mp4", "f4v":
		return "video/mp4"
	case "m4v":
		return "video/x-m4v"
	case "mkv":
		return "video/x-matroska"
	case "webm":
		return "video/webm"
	case "wmv":
		return "video/x-ms-wmv"
	case "vob":
		return "video/mpeg"
	case "flv":
		return "video/x-flv"
	case "ts", "m2ts", "mts":
		return "video/mp2t"
	case "3gp":
		return "video/3gpp"
	case "rm":
		return "application/vnd.rn-realmedia"
	case "rmvb":
		return "application/vnd.rn-realmedia-vbr"
	}
	if _, contentType := jellyfinContainerFamily(ext); contentType != "" {
		return contentType
	}
	if contentType := mime.TypeByExtension(strings.ToLower(filepath.Ext(path))); contentType != "" {
		return contentType
	}
	return "application/octet-stream"
}

// A suffix alone cannot establish that a differently named codec/container profile is supported.
// ffprobe's fresh snapshot must confirm provenance before using an alias in negotiation.
func jellyfinProbedLegacyContainer(path string, snapshot models.VideoTechnicalMetadata) string {
	container, _ := jellyfinContainerFamily(jellyfinFileContainer(path))
	if container != "" {
		for _, part := range strings.Split(snapshot.FormatName, ",") {
			if strings.EqualFold(strings.TrimSpace(part), container) {
				return container
			}
		}
	}
	return ""
}

// jellyfinStreamSummary is what the stream snapshot contributes to the item DTO besides the
// MediaSource itself: Jellyfin repeats MediaStreams, Width/Height and HasSubtitles at the top level.
type jellyfinStreamSummary struct {
	streams      []map[string]interface{}
	width        int
	height       int
	hasSubtitles bool
}

func (s *JellyfinServer) mediaSources(r *http.Request, video models.Video) ([]map[string]interface{}, jellyfinStreamSummary, error) {
	var rows []models.MediaStream
	if err := database.DB.WithContext(r.Context()).Where("video_id = ?", video.ID).Order("stream_index").Find(&rows).Error; err != nil {
		return nil, jellyfinStreamSummary{}, err
	}
	sources, summary := jellyfinMediaSourcesFromStreams(video, rows)
	return sources, summary, nil
}

func jellyfinMediaSourcesFromStreams(video models.Video, rows []models.MediaStream) ([]map[string]interface{}, jellyfinStreamSummary) {
	summary := jellyfinStreamSummary{streams: []map[string]interface{}{}}
	nextIndex := 0
	var audioIndex *int
	audioDefault := false
	for _, row := range rows {
		stream := jellyfinStreamDTO(row)
		if stream == nil {
			continue
		}
		if row.StreamIndex >= nextIndex {
			nextIndex = row.StreamIndex + 1
		}
		summary.streams = append(summary.streams, stream)
		switch row.StreamType {
		case "video":
			if !row.IsAttachedPic && summary.width == 0 && row.Width != nil && row.Height != nil {
				summary.width, summary.height = *row.Width, *row.Height
			}
		case "audio":
			// Like Jellyfin, the first default-flagged track is the primary audio track.
			if audioIndex == nil || (row.IsDefault && !audioDefault) {
				index := row.StreamIndex
				audioIndex, audioDefault = &index, row.IsDefault
			}
		case "subtitle":
			summary.hasSubtitles = true
		}
	}
	if summary.width == 0 {
		summary.width, summary.height = video.Width, video.Height
	}
	id := jellyfinID(jellyVideo, video.ID)
	if info, err := os.Lstat(jellyfinSubtitlePath(video)); err == nil && info.Mode().IsRegular() {
		summary.hasSubtitles = true
		summary.streams = append(summary.streams, map[string]interface{}{"Index": nextIndex, "Type": "Subtitle", "Codec": "srt", "IsDefault": false, "IsForced": false, "IsExternal": true, "IsTextSubtitleStream": true, "SupportsExternalStream": true, "DeliveryMethod": "External", "DeliveryUrl": fmt.Sprintf("/Videos/%s/%s/Subtitles/%d/Stream.srt", id, id, nextIndex), "DisplayTitle": "外置字幕"})
	}
	container := jellyfinFileContainer(video.Path)
	streamPath := "/Videos/" + id + "/stream"
	switch container {
	case "", "mp4", "mkv", "webm":
	default:
		streamPath += "." + container
	}
	source := map[string]interface{}{"Id": id, "Name": video.Name, "Path": video.Name, "Protocol": "File", "Type": "Default", "Container": container, "Size": video.Size, "RunTimeTicks": int64(video.Duration * 1e7), "SupportsDirectPlay": true, "SupportsDirectStream": false, "SupportsTranscoding": false, "IsRemote": false, "RequiresOpening": false, "RequiresClosing": false, "MediaStreams": summary.streams, "DirectStreamUrl": streamPath + "?Static=true", "DefaultAudioStreamIndex": audioIndex}
	if video.Duration > 0 {
		source["Bitrate"] = int64(float64(video.Size) * 8 / video.Duration)
	}
	return []map[string]interface{}{source}, summary
}

func (s *JellyfinServer) servePlayback(w http.ResponseWriter, r *http.Request, parts []string) {
	if len(parts) >= 2 && parts[0] == "sessions" {
		s.playbackProgress(w, r, parts)
		return
	}
	if len(parts) < 3 {
		jellyfinError(w, 404, "资源不存在")
		return
	}
	kind, id, err := jellyfinParseID(parts[1])
	if err == nil && (kind == jellyPerson || kind == jellyCollection) && parts[0] == "items" && (len(parts) == 4 || len(parts) == 5) && parts[2] == "images" && parts[3] == "primary" {
		s.serveEntityImage(w, r, kind, id)
		return
	}
	if err != nil || kind != jellyVideo {
		jellyfinError(w, 404, "视频不存在")
		return
	}
	video, err := s.visiblePlaybackVideo(r, id)
	if s.libraryError(w, err) {
		return
	}
	if parts[0] == "items" && len(parts) == 3 && parts[2] == "playbackinfo" {
		if r.Method != "POST" && r.Method != "GET" {
			jellyfinError(w, 405, "方法不支持")
			return
		}
		var input struct {
			UserId              string
			EnableDirectPlay    *bool
			MediaSourceId       string
			MaxStreamingBitrate *int64
			DeviceProfile       *jellyfinDeviceProfile
		}
		if r.Method == "POST" && r.ContentLength != 0 {
			if !jellyfinDecode(w, r, &input) {
				return
			}
			if input.UserId != "" && strings.ReplaceAll(input.UserId, "-", "") != jellyfinUserID {
				jellyfinError(w, 403, "用户无效")
				return
			}
			if input.MediaSourceId != "" && input.MediaSourceId != jellyfinID(jellyVideo, id) {
				jellyfinError(w, 400, "媒体源无效")
				return
			}
		}
		if raw := jellyfinParam(r.URL.Query(), "EnableDirectPlay"); raw != "" {
			value, err := strconv.ParseBool(raw)
			if err != nil {
				jellyfinError(w, 400, "直播放参数无效")
				return
			}
			input.EnableDirectPlay = &value
		}
		if raw := jellyfinParam(r.URL.Query(), "MaxStreamingBitrate"); raw != "" {
			value, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || value < 0 {
				jellyfinError(w, 400, "码率参数无效")
				return
			}
			input.MaxStreamingBitrate = &value
		}
		if input.EnableDirectPlay != nil && !*input.EnableDirectPlay {
			jellyfinNoCompatibleStream(w)
			return
		}
		info, err := os.Stat(video.Path)
		if err != nil || !info.Mode().IsRegular() {
			jellyfinError(w, 404, "视频文件不可用")
			return
		}
		var snapshot models.VideoTechnicalMetadata
		probeErr := database.DB.WithContext(r.Context()).First(&snapshot, "video_id = ?", id).Error
		if probeErr != nil && !errors.Is(probeErr, gorm.ErrRecordNotFound) {
			s.libraryError(w, probeErr)
			return
		}
		source := services.NewMediaProbeFingerprint(info.Size(), info.ModTime().UnixNano())
		fresh := probeErr == nil && source.MatchesSnapshot(snapshot)
		if !fresh {
			if s.probe == nil {
				jellyfinError(w, 503, "视频技术信息不可用")
				return
			}
			ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
			defer cancel()
			sourceVersion := services.VideoSourceVersion(id, source.Size(), source.ModTimeNS())
			if err := s.probe.EnsureSnapshotForSource(ctx, id, sourceVersion); err != nil {
				jellyfinError(w, 503, "无法读取原片技术信息，请在桌面检查 ffprobe")
				return
			}
			video, err = s.visiblePlaybackVideo(r, id)
			if s.libraryError(w, err) {
				return
			}
			if err := database.DB.WithContext(r.Context()).First(&snapshot, "video_id = ?", id).Error; s.libraryError(w, err) {
				return
			}
			current, err := services.MediaProbeStat(video.Path)
			if err != nil || !source.Matches(current) || !current.MatchesSnapshot(snapshot) {
				jellyfinError(w, 503, "原片已变化，请重试")
				return
			}
		}
		var streams []models.MediaStream
		if err := database.DB.WithContext(r.Context()).Where("video_id = ?", id).Order("stream_index").Find(&streams).Error; s.libraryError(w, err) {
			return
		}
		checkDirectPlay := jellyfinCanDirectPlay
		identity, _ := r.Context().Value(jellyfinIdentityKey{}).(jellyfinIdentity)
		if jellyfinIsFileballClient(r, s.sessionClient(identity)) {
			checkDirectPlay = jellyfinCanFileballDirectPlay
		}
		ok, reason := checkDirectPlay(*video, snapshot, streams, input.DeviceProfile, input.MaxStreamingBitrate)
		if !ok {
			log.Printf("[Jellyfin] PlaybackInfo 视频 %d 不可直放：%s", id, jellyfinLogSafe(reason, 240))
			jellyfinNoCompatibleStream(w)
			return
		}
		sources, _ := jellyfinMediaSourcesFromStreams(*video, streams)
		if container := jellyfinProbedLegacyContainer(video.Path, snapshot); container != "" {
			sources[0]["Container"] = container
			sources[0]["DirectStreamUrl"] = "/Videos/" + jellyfinID(jellyVideo, id) + "/stream." + container + "?Static=true"
		}
		playID, err := jellyfinRandom(16)
		if s.libraryError(w, err) {
			return
		}
		jellyfinJSON(w, map[string]interface{}{"MediaSources": sources, "PlaySessionId": playID})
		return
	}
	if r.Method != "GET" && r.Method != "HEAD" {
		jellyfinError(w, 405, "方法不支持")
		return
	}
	if parts[0] == "items" && (len(parts) == 4 || len(parts) == 5) && parts[2] == "images" && parts[3] == "primary" {
		if s.thumbnail == nil {
			jellyfinError(w, 404, "封面不可用")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
		defer cancel()
		media, err := s.thumbnail.ResolveThumbnail(ctx, id)
		if err != nil {
			jellyfinError(w, 404, "封面不可用")
			return
		}
		jellyfinServeFile(w, r, media.Path, "image/jpeg", "")
		return
	}
	if parts[0] == "items" && len(parts) == 3 && parts[2] == "download" {
		// Fileball's download/"play via path" action fetches the original through this route.
		jellyfinServeFile(w, r, video.Path, jellyfinOriginalContentType(video.Path), filepath.Base(video.Path))
		return
	}
	if parts[0] == "videos" && len(parts) == 3 && (parts[2] == "stream" || strings.HasPrefix(parts[2], "stream.")) {
		original := jellyfinFileContainer(video.Path)
		requested := strings.TrimPrefix(parts[2], "stream.")
		originalFamily, _ := jellyfinContainerFamily(original)
		requestedFamily, _ := jellyfinContainerFamily(requested)
		sameFamily := originalFamily != "" && originalFamily == requestedFamily
		if parts[2] != "stream" && (requested == "" || requested != original && !sameFamily) {
			jellyfinError(w, 400, "此服务不提供转封装或转码")
			return
		}
		if raw := jellyfinParam(r.URL.Query(), "MediaSourceId"); raw != "" && raw != jellyfinID(jellyVideo, id) {
			jellyfinError(w, 400, "媒体源无效")
			return
		}
		if raw := jellyfinParam(r.URL.Query(), "Static"); raw != "" && !strings.EqualFold(raw, "true") {
			jellyfinError(w, 400, "仅支持原片直播放")
			return
		}
		jellyfinServeFile(w, r, video.Path, jellyfinOriginalContentType(video.Path), "")
		return
	}
	if parts[0] == "videos" && len(parts) == 6 && parts[2] == jellyfinID(jellyVideo, id) && parts[3] == "subtitles" && parts[5] == "stream.srt" {
		index, err := strconv.Atoi(parts[4])
		if err != nil {
			jellyfinError(w, 404, "字幕不存在")
			return
		}
		sources, _, err := s.mediaSources(r, *video)
		if s.libraryError(w, err) {
			return
		}
		valid := false
		for _, stream := range sources[0]["MediaStreams"].([]map[string]interface{}) {
			if stream["IsExternal"] == true && stream["Index"] == index {
				valid = true
			}
		}
		if !valid {
			jellyfinError(w, 404, "字幕不存在")
			return
		}
		jellyfinServeFile(w, r, jellyfinSubtitlePath(*video), "application/x-subrip; charset=utf-8", "")
		return
	}
	jellyfinError(w, 404, "不支持的播放接口")
}

// jellyfinServeFile streams one local file; a non-empty attachment name adds a download disposition
// only once the file is known to be readable, so error bodies never carry it.
func jellyfinServeFile(w http.ResponseWriter, r *http.Request, path, contentType, attachment string) {
	file, err := os.Open(path)
	if err != nil {
		jellyfinError(w, 404, "媒体文件不可用")
		return
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() {
		jellyfinError(w, 404, "媒体文件不可用")
		return
	}
	if attachment != "" {
		w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": attachment}))
	}
	w.Header().Set("Content-Type", contentType)
	http.ServeContent(w, r, info.Name(), info.ModTime(), file)
}

func (s *JellyfinServer) mutateUserData(w http.ResponseWriter, r *http.Request, parts []string) {
	if len(parts) != 4 || (r.Method != "POST" && r.Method != "DELETE") {
		jellyfinError(w, 405, "方法不支持")
		return
	}
	kind, id, err := jellyfinParseID(parts[3])
	if err != nil || kind != jellyVideo {
		jellyfinError(w, 404, "视频不存在")
		return
	}
	s.writes.Lock()
	defer s.writes.Unlock()
	identity, _ := r.Context().Value(jellyfinIdentityKey{}).(jellyfinIdentity)
	if jellyfinRejectUnauthorized(w, s.authorized(identity)) {
		return
	}
	if _, err := s.visibleVideo(r, id); s.libraryError(w, err) {
		return
	}
	var video *models.Video
	action := services.MediaStateActionWatched
	if parts[2] == "favoriteitems" {
		action = services.MediaStateActionFavorite
		video, err = s.video.SetVideoFavorite(id, r.Method == "POST")
	} else {
		video, err = s.video.SetVideoWatched(id, r.Method == "POST")
	}
	if s.libraryError(w, err) {
		return
	}
	services.PublishMediaStateChange(services.MediaStateKindVideo, action, services.MediaStateSourceJellyfin, []uint{id}, nil)
	jellyfinJSON(w, jellyfinUserData(*video))
}

func (s *JellyfinServer) playbackProgress(w http.ResponseWriter, r *http.Request, parts []string) {
	if r.Method != "POST" || !(len(parts) == 2 && parts[1] == "playing" || len(parts) == 3 && parts[1] == "playing" && (parts[2] == "progress" || parts[2] == "stopped")) {
		jellyfinError(w, 404, "不支持的会话接口")
		return
	}
	var input struct {
		ItemId        string
		PositionTicks *int64
		PlaySessionId string
	}
	if !jellyfinDecode(w, r, &input) {
		return
	}
	kind, id, err := jellyfinParseID(input.ItemId)
	if err != nil || kind != jellyVideo {
		jellyfinError(w, 400, "视频 ID 无效")
		return
	}
	if input.PositionTicks != nil && *input.PositionTicks < 0 {
		jellyfinError(w, 400, "观看进度不能为负数")
		return
	}
	s.writes.Lock()
	defer s.writes.Unlock()
	identity, _ := r.Context().Value(jellyfinIdentityKey{}).(jellyfinIdentity)
	if jellyfinRejectUnauthorized(w, s.authorized(identity)) {
		return
	}
	// 仍要走一遍可见性校验：看不见的视频不该被它的进度上报改状态。
	video, err := s.visibleVideo(r, id)
	if s.libraryError(w, err) {
		return
	}
	// 有效观看（jellyfin_view）按播放会话去重：开始上报只立累计起点，进度与停止上报才判阈值与看完。
	deviceID, _ := jellyfinClientInfo(r)
	viewKeys := s.viewSessions.Keys(id, strings.TrimSpace(input.PlaySessionId), deviceID, identity.token, s.now())
	started, stopped := len(parts) == 2, len(parts) == 3 && parts[2] == "stopped"
	if input.PositionTicks == nil && stopped {
		s.viewSessions.Forget(viewKeys.Session)
	}
	if input.PositionTicks != nil {
		seconds := float64(*input.PositionTicks) / 1e7
		// 「算不算看完」统一由服务层按同一个容差判，这里只负责把位置报上去：
		// 早先这里自己要求 seconds >= duration，比内嵌播放器那条路严，同一部片
		// 在两个客户端上会得出不同的已看结论。
		// Jellyfin 客户端上报的就是它当前的播放位置，按最近一次写入为准（允许往回写）；
		// 时长由服务层取库里的值。
		if _, err = s.video.UpdateVideoWatchProgress(id, seconds, 0, false, services.WatchProgressOriginResume); s.libraryError(w, err) {
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionProgress, services.MediaStateSourceJellyfin, []uint{id}, nil)
		if started {
			s.viewSessions.Advance(viewKeys.Session, seconds, s.now(), false)
		} else {
			s.recordJellyfinView(*video, viewKeys, seconds, stopped)
		}
	}
	w.WriteHeader(204)
}

// Profile negotiation is deliberately limited to original files. An unknown
// condition is not evidence that the client can decode the source.
// IsRequired defaults to true, matching Jellyfin's ProfileCondition constructor.
type jellyfinProfileCondition struct {
	Condition  string
	Property   string
	Value      string
	IsRequired *bool
}
type jellyfinCodecProfile struct {
	Type            string
	Codec           string
	Container       string
	SubContainer    string
	Conditions      []jellyfinProfileCondition
	ApplyConditions []jellyfinProfileCondition
}
type jellyfinDeviceProfile struct {
	MaxStaticBitrate    *int64
	MaxStreamingBitrate *int64
	DirectPlayProfiles  []struct{ Type, Container, VideoCodec, AudioCodec string }
	CodecProfiles       []jellyfinCodecProfile
	ContainerProfiles   []jellyfinCodecProfile
}

func jellyfinNoCompatibleStream(w http.ResponseWriter) {
	jellyfinJSON(w, map[string]interface{}{"MediaSources": []interface{}{}, "ErrorCode": "NoCompatibleStream"})
}

// jellyfinCodecName folds Jellyfin's codec aliases so client profiles and ffprobe names compare.
func jellyfinCodecName(name string) string {
	name = strings.ToLower(strings.TrimSpace(name))
	switch name {
	case "avc1":
		return "h264"
	case "h265", "hev1", "hvc1":
		return "hevc"
	case "mp4a":
		return "aac"
	case "xvid", "divx", "dx50", "mp4v":
		return "mpeg4"
	case "ac-3":
		return "ac3"
	case "e-ac-3":
		return "eac3"
	case "wav", "twos", "sowt", "lpcm", "pcm", "pcm_s16le", "pcm_s16be", "pcm_u8", "pcm_s24le", "pcm_s24be", "pcm_s32le", "pcm_s32be", "pcm_f32le", "pcm_f32be", "pcm_alaw", "pcm_mulaw":
		return "pcm"
	}
	return name
}

// jellyfinCodecMatches follows ContainerHelper.ContainsContainer: an empty list matches
// everything and a leading "-" turns the list into an exclusion list.
func jellyfinCodecMatches(list, value string) bool {
	return jellyfinProfileNameMatches(list, value, jellyfinCodecName)
}

func jellyfinProfileNameMatches(list, value string, normalize func(string) string) bool {
	if list == "" {
		return true
	}
	negative := strings.HasPrefix(list, "-")
	value = normalize(value)
	for _, entry := range strings.Split(strings.TrimPrefix(list, "-"), ",") {
		if normalize(entry) == value {
			return !negative
		}
	}
	return negative
}

// jellyfinCanDirectPlay reports whether the original file satisfies the client profile and,
// when it does not, a reason built only from codec, container and condition names (D-03).
func jellyfinCanDirectPlay(video models.Video, snapshot models.VideoTechnicalMetadata, streams []models.MediaStream, profile *jellyfinDeviceProfile, maxBitrate *int64) (bool, string) {
	return jellyfinCheckDirectPlay(video, snapshot, streams, profile, maxBitrate, "")
}

func jellyfinIsFileballClient(r *http.Request, sessionClient string) bool {
	_, reqClient := jellyfinClientInfo(r)
	for _, client := range []string{reqClient, sessionClient, r.Header.Get("User-Agent")} {
		name := strings.ToLower(client)
		for _, alias := range []string{"fileball", "filebar", "filebox", "me.shuifeng.filebox"} {
			if strings.Contains(name, alias) {
				return true
			}
		}
	}
	return false
}

func jellyfinFileballDirectContainer(path string, snapshot models.VideoTechnicalMetadata) string {
	if container := jellyfinProbedLegacyContainer(path, snapshot); container != "" {
		return container
	}
	ext := jellyfinFileContainer(path)
	if container, _ := jellyfinContainerFamily(ext); container != "" {
		return container
	}
	switch ext {
	case "mp4", "mkv", "webm", "m4v", "flv", "f4v", "ts", "m2ts", "mts", "3gp", "vob", "rm", "rmvb", "ogv", "ogg":
		return ext
	}
	for _, part := range strings.Split(snapshot.FormatName, ",") {
		switch name := strings.ToLower(strings.TrimSpace(part)); name {
		case "avi", "mov", "asf", "mpeg", "mp4", "flv", "webm", "rm", "ogg":
			return name
		case "mpegts":
			return "ts"
		case "matroska":
			return "mkv"
		}
	}
	return ""
}

func jellyfinCanFileballDirectPlay(video models.Video, snapshot models.VideoTechnicalMetadata, streams []models.MediaStream, profile *jellyfinDeviceProfile, maxBitrate *int64) (bool, string) {
	return jellyfinCheckDirectPlay(video, snapshot, streams, profile, maxBitrate, jellyfinFileballDirectContainer(video.Path, snapshot))
}

// Fileball's generic profile can omit containers and codecs its player can open.
// For recognized containers, skip the allowlist and generic profile conditions.
func jellyfinCheckDirectPlay(video models.Video, snapshot models.VideoTechnicalMetadata, streams []models.MediaStream, profile *jellyfinDeviceProfile, maxBitrate *int64, fileballContainer string) (bool, string) {
	var mainVideo, mainAudio *models.MediaStream
	for i := range streams {
		stream := &streams[i]
		if stream.StreamType == "video" && !stream.IsAttachedPic && mainVideo == nil {
			mainVideo = stream
		}
		// Like Jellyfin, the first default-flagged track is the primary audio track.
		if stream.StreamType == "audio" && (mainAudio == nil || (stream.IsDefault && !mainAudio.IsDefault)) {
			mainAudio = stream
		}
	}
	if mainVideo == nil {
		return false, "技术快照中没有视频流"
	}
	bitrate := int64(0)
	if snapshot.TotalBitRate != nil {
		bitrate = *snapshot.TotalBitRate
	} else if video.Duration > 0 {
		bitrate = int64(float64(video.Size) * 8 / video.Duration)
	}
	limits := []*int64{maxBitrate}
	if profile != nil {
		limits = append(limits, profile.MaxStaticBitrate, profile.MaxStreamingBitrate)
	}
	for _, limit := range limits {
		if limit != nil && (*limit < 0 || (*limit > 0 && (bitrate <= 0 || bitrate > *limit))) {
			return false, fmt.Sprintf("码率 %d 不满足客户端上限 %d", bitrate, *limit)
		}
	}
	if profile == nil {
		return true, ""
	}
	container := jellyfinFileContainer(video.Path)
	verifiedFamily := jellyfinProbedLegacyContainer(video.Path, snapshot)
	if fileballContainer != "" {
		container, verifiedFamily = fileballContainer, fileballContainer
	}
	containerMatches := func(list string) bool {
		return jellyfinProfileNameMatches(list, container, func(name string) string {
			name = strings.ToLower(strings.TrimSpace(name))
			if family, _ := jellyfinContainerFamily(name); verifiedFamily != "" && family == verifiedFamily {
				return family
			}
			return name
		})
	}
	audioCodec := ""
	if mainAudio != nil {
		audioCodec = mainAudio.CodecName
	}
	matched := fileballContainer != ""
	for _, direct := range profile.DirectPlayProfiles {
		if !strings.EqualFold(direct.Type, "Video") {
			continue
		}
		if fileballContainer != "" {
			if strings.HasPrefix(direct.Container, "-") && !containerMatches(direct.Container) {
				return false, fmt.Sprintf("DirectPlayProfiles 排除了 container=%s", container)
			}
			continue
		}
		if !containerMatches(direct.Container) || !jellyfinCodecMatches(direct.VideoCodec, mainVideo.CodecName) {
			continue
		}
		if mainAudio != nil && !jellyfinCodecMatches(direct.AudioCodec, audioCodec) {
			continue
		}
		matched = true
		break
	}
	if !matched {
		return false, fmt.Sprintf("DirectPlayProfiles 不含 container=%s video=%s audio=%s", container, mainVideo.CodecName, audioCodec)
	}
	for _, restriction := range append(append([]jellyfinCodecProfile{}, profile.CodecProfiles...), profile.ContainerProfiles...) {
		if (fileballContainer != "" && restriction.Container == "") || !containerMatches(restriction.Container) {
			continue
		}
		// Jellyfin consults only Video and VideoAudio profiles for video items; SubContainer only
		// replaces Container for hls transcoding profiles, so the Container check above already decides.
		stream := mainVideo
		switch {
		case strings.EqualFold(restriction.Type, "VideoAudio"):
			stream = mainAudio
		case restriction.Type == "" || strings.EqualFold(restriction.Type, "Video"):
		default:
			continue
		}
		if stream == nil || !jellyfinCodecMatches(restriction.Codec, stream.CodecName) {
			continue
		}
		// ApplyConditions decide whether the profile applies, using the same unknown-value rules.
		applies := true
		for _, condition := range restriction.ApplyConditions {
			if !jellyfinMeetsCondition(video, *stream, streams, condition) {
				applies = false
				break
			}
		}
		if !applies {
			continue
		}
		for _, condition := range restriction.Conditions {
			if !jellyfinMeetsCondition(video, *stream, streams, condition) {
				return false, fmt.Sprintf("%s profile codec=%s 条件不成立：%s %s %s", restriction.Type, stream.CodecName, condition.Property, condition.Condition, condition.Value)
			}
		}
	}
	return true, ""
}

// jellyfinMeetsCondition mirrors Jellyfin's ConditionProcessor: a value this model cannot
// determine satisfies the condition only when the client marked it IsRequired=false.
func jellyfinMeetsCondition(video models.Video, stream models.MediaStream, streams []models.MediaStream, c jellyfinProfileCondition) bool {
	required := c.IsRequired == nil || *c.IsRequired
	var value string
	switch property := strings.ToLower(c.Property); property {
	case "numaudiostreams", "numvideostreams":
		count := 0
		for _, s := range streams {
			if (property == "numaudiostreams" && s.StreamType == "audio") || (property == "numvideostreams" && s.StreamType == "video" && !s.IsAttachedPic) {
				count++
			}
		}
		value = strconv.Itoa(count)
	case "issecondaryaudio":
		// Only the default audio track is negotiated, so it is never the secondary one.
		value = "false"
	case "videorange":
		if stream.IsHDR != nil {
			value = map[bool]string{true: "HDR", false: "SDR"}[*stream.IsHDR]
		}
	case "videorangetype":
		// The HDR flavour (HDR10/HLG/DOVI) is not stored, so only SDR is a known value.
		if stream.IsHDR != nil && !*stream.IsHDR {
			value = "SDR"
		}
	case "width":
		if stream.Width != nil {
			value = strconv.Itoa(*stream.Width)
		} else if video.Width > 0 {
			value = strconv.Itoa(video.Width)
		}
	case "height":
		if stream.Height != nil {
			value = strconv.Itoa(*stream.Height)
		} else if video.Height > 0 {
			value = strconv.Itoa(video.Height)
		}
	case "audiobitrate", "videobitrate":
		if stream.BitRate != nil {
			value = strconv.FormatInt(*stream.BitRate, 10)
		}
	case "audiochannels":
		if stream.Channels != nil {
			value = strconv.Itoa(*stream.Channels)
		}
	case "audiosamplerate":
		if stream.SampleRate != nil {
			value = strconv.FormatInt(*stream.SampleRate, 10)
		}
	case "videobitdepth":
		if stream.BitsPerRawSample != nil {
			value = strconv.Itoa(*stream.BitsPerRawSample)
		}
	case "videoprofile":
		value = stream.Profile
	case "videoframerate":
		numerator, denominator, ok := strings.Cut(stream.AvgFrameRate, "/")
		if ok {
			a, e1 := strconv.ParseFloat(numerator, 64)
			b, e2 := strconv.ParseFloat(denominator, 64)
			if e1 == nil && e2 == nil && b > 0 {
				value = strconv.FormatFloat(a/b, 'f', 6, 64)
			}
		}
	default:
		// Properties this model does not store (IsAnamorphic, VideoLevel, …) stay unknown.
	}
	if value == "" {
		return !required
	}
	switch strings.ToLower(c.Condition) {
	case "equals":
		return strings.EqualFold(value, c.Value)
	case "notequals":
		return !strings.EqualFold(value, c.Value)
	case "equalsany":
		for _, expected := range strings.Split(c.Value, "|") {
			if strings.EqualFold(value, expected) {
				return true
			}
		}
		return false
	case "lessthanequal", "greaterthanequal":
		a, e1 := strconv.ParseFloat(value, 64)
		b, e2 := strconv.ParseFloat(c.Value, 64)
		if e1 != nil || e2 != nil || math.IsNaN(a) || math.IsNaN(b) || math.IsInf(a, 0) || math.IsInf(b, 0) {
			return false
		}
		if strings.EqualFold(c.Condition, "LessThanEqual") {
			return a <= b
		}
		return a >= b
	default:
		return false
	}
}
