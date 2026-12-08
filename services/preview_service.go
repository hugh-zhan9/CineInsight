package services

import (
	"context"
	"errors"
	"fmt"
	"mime"
	"os"
	"path/filepath"
	"strings"
	"time"
	"video-master/models"
)

const previewMediaRoutePrefix = "/preview/media/"

type PreviewSession struct {
	NativeSource   *NativePlaybackSource    `json:"native_source,omitempty"`
	VideoID        uint                     `json:"video_id"`
	Mode           string                   `json:"mode"`
	DisplayName    string                   `json:"display_name"`
	SourceVersion  string                   `json:"source_version,omitempty"`
	InlineSource   *PreviewSourceDescriptor `json:"inline_source,omitempty"`
	SeekSprite     *SeekSpriteDescriptor    `json:"seek_sprite,omitempty"`
	ExternalAction *PreviewExternalAction   `json:"external_action,omitempty"`
	ReasonCode     string                   `json:"reason_code,omitempty"`
	ReasonMessage  string                   `json:"reason_message,omitempty"`
	// Proxy 只在这次内嵌预览走的是播放代理时出现（D-004），供界面标注「经代理」。
	Proxy *PreviewProxyDescriptor `json:"proxy,omitempty"`
}

// PreviewProxyDescriptor 描述本次预览命中的播放代理。
// 不含路径：代理是隐藏派生文件，路由形态与无代理时逐字节一致。
type PreviewProxyDescriptor struct {
	Strategy string `json:"strategy"`
	Size     int64  `json:"size"`
}

type PreviewSourceDescriptor struct {
	LocatorStrategy string `json:"locator_strategy"`
	LocatorValue    string `json:"locator_value"`
	MIME            string `json:"mime"`
}

type PreviewExternalAction struct {
	ActionID    string `json:"action_id"`
	ButtonLabel string `json:"button_label"`
	Hint        string `json:"hint"`
}

type PreviewMedia struct {
	Path        string
	DisplayName string
	MIME        string
	ModTime     time.Time
}

// playbackProxyMIME 是代理产物的 MIME。代理一律是 mp4，所以是个常量而不是查表——
// 这一行有意与 inlinePreviewMIMEs 分开：那张白名单说的是"源文件能不能直接内嵌"，
// 一个字都不许为代理改动（4.1.5 不变行为）。
const PlaybackProxyMIME = playbackProxyMIME
const playbackProxyMIME = "video/mp4"

var inlinePreviewMIMEs = map[string]string{
	".mp4":  "video/mp4",
	".m4v":  "video/x-m4v",
	".webm": "video/webm",
	".ogv":  "video/ogg",
	".ogg":  "video/ogg",
}

func (s *VideoService) GetPreviewSession(videoID uint) (*PreviewSession, error) {
	video, err := s.GetVideo(videoID)
	if err != nil {
		return nil, err
	}

	info, err := os.Stat(video.Path)
	if err != nil {
		if os.IsNotExist(err) {
			return &PreviewSession{
				VideoID:       video.ID,
				Mode:          "unsupported",
				DisplayName:   video.Name,
				ReasonCode:    "file_missing",
				ReasonMessage: "源文件不存在，当前无法预览。",
			}, nil
		}
		return nil, fmt.Errorf("检查预览文件失败: %w", err)
	}
	if info.IsDir() {
		return &PreviewSession{
			VideoID:       video.ID,
			Mode:          "unsupported",
			DisplayName:   video.Name,
			ReasonCode:    "path_is_directory",
			ReasonMessage: "当前路径不是可预览的视频文件。",
		}, nil
	}
	sourceVersion := videoSourceVersion(video.ID, info.Size(), info.ModTime().UnixNano())

	// 先看有没有有效代理，有就用（D-PC26、PLAY-05）——包括白名单命中的文件：扩展名是 mp4
	// 不代表内嵌 <video> 解得了（HEVC 无 hvc1、高码率等），用户专门生成的代理不该永远用不上。
	// 路由形态一个字都不改：locator 仍是 previewMediaPath(id)，换源发生在 ResolvePreviewMedia 里。
	// inlinePreviewMIMEs 本身不改（TestInlinePreviewMIMEsUnchanged）；正式播放永远打开源文件。
	if proxy := s.playbackProxies().resolveValidProxy(video.ID, playbackProxyFingerprintOf(info), true); proxy != nil {
		return &PreviewSession{
			VideoID:       video.ID,
			Mode:          "inline",
			DisplayName:   video.Name,
			SourceVersion: sourceVersion,
			InlineSource: &PreviewSourceDescriptor{
				LocatorStrategy: "asset_route",
				LocatorValue:    previewMediaPath(video.ID),
				MIME:            playbackProxyMIME,
			},
			SeekSprite: SeekSpriteIndex(video.ID, video.Duration),
			Proxy:      &PreviewProxyDescriptor{Strategy: proxy.Strategy, Size: proxy.OutputSize},
		}, nil
	}

	// 没有代理时按实际编码判定（2026-10-13「直接播 + 自动代理」，preview_direct_play.go）：能直放的
	// 直接内嵌源文件；不能的返回 proxy-preparing，由预览宿主按 owner 自动请求代理（RequestPreviewProxy），
	// 就绪后重取会话切到内嵌；预计产物太大时返回 proxy-manual，只给手动生成。编码判不出来、没有代理服务
	// 或本机没有 ffmpeg 时按扩展名沿用旧行为。
	decision := s.desktopPreviewPlan(*video, playbackProxyFingerprintOf(info))
	if decision.Route == desktopPreviewDirect {
		return inlineSourceSession(video, sourceVersion, decision.MIME), nil
	}
	if proxies := s.playbackProxies(); decision.Route == desktopPreviewProxy && proxies != nil {
		session := &PreviewSession{
			VideoID:        video.ID,
			Mode:           "proxy-preparing",
			DisplayName:    video.Name,
			SourceVersion:  sourceVersion,
			ExternalAction: previewExternalAction(),
			ReasonCode:     "proxy_required",
			ReasonMessage:  "这个文件的格式或编码不能在应用内直接播放，需要先生成播放代理。",
		}
		// 与 EnqueueAuto 同一个判定（autoProxyGuard）：太大只给手动；没有 ffmpeg 按旧行为。
		var tooLarge *AutoProxyTooLargeError
		switch err := proxies.autoProxyGuard(decision.Snapshot, true, info.Size(), video.Duration); {
		case err == nil:
			return session, nil
		case errors.As(err, &tooLarge):
			session.Mode = "proxy-manual"
			session.ReasonCode = "proxy_too_large"
			session.ReasonMessage = autoProxyTooLargeMessage(tooLarge.Estimate)
			return session, nil
		}
	}

	if mimeType, ok := inlinePreviewMIME(video.Path); ok {
		return inlineSourceSession(video, sourceVersion, mimeType), nil
	}

	return &PreviewSession{
		VideoID:        video.ID,
		Mode:           "external-preview",
		DisplayName:    video.Name,
		SourceVersion:  sourceVersion,
		ExternalAction: previewExternalAction(),
		ReasonCode:     "inline_not_supported",
		ReasonMessage:  "当前文件格式不适合在应用内稳定预览，可改用系统播放器预览。",
	}, nil
}

// inlineSourceSession 是直接内嵌源文件的会话：locator 是 previewMediaPath(id)，字节由 ResolvePreviewMedia 给。
func inlineSourceSession(video *models.Video, sourceVersion, mimeType string) *PreviewSession {
	return &PreviewSession{
		VideoID:       video.ID,
		Mode:          "inline",
		DisplayName:   video.Name,
		SourceVersion: sourceVersion,
		InlineSource: &PreviewSourceDescriptor{
			LocatorStrategy: "asset_route",
			LocatorValue:    previewMediaPath(video.ID),
			MIME:            mimeType,
		},
		SeekSprite: SeekSpriteIndex(video.ID, video.Duration),
	}
}

func previewExternalAction() *PreviewExternalAction {
	return &PreviewExternalAction{
		ActionID:    "preview_externally",
		ButtonLabel: "使用系统播放器预览",
		Hint:        "将使用系统播放器进行预览，不计正式播放统计，这不是正式播放。",
	}
}

func (s *VideoService) ResolvePreviewMedia(videoID uint) (*PreviewMedia, error) {
	video, err := s.GetVideo(videoID)
	if err != nil {
		return nil, err
	}

	info, err := os.Stat(video.Path)
	if err != nil {
		return nil, err
	}
	if info.IsDir() {
		return nil, fmt.Errorf("预览路径不是文件")
	}

	// 与 GetPreviewSession 同一顺序：有有效代理就下发代理字节（D-PC26），会话说走代理、
	// 字节却是源文件的错位不会出现。
	if proxy := s.playbackProxies().resolveValidProxy(video.ID, playbackProxyFingerprintOf(info), true); proxy != nil {
		proxyInfo, statErr := os.Stat(proxy.Path)
		if statErr == nil {
			return &PreviewMedia{
				Path:        proxy.Path,
				DisplayName: video.Name,
				MIME:        playbackProxyMIME,
				ModTime:     proxyInfo.ModTime(),
			}, nil
		}
	}
	mimeType, ok := inlinePreviewMIME(video.Path)
	if !ok {
		// .mov 按编码直放时要报 video/quicktime（GetPreviewSession 给的是同一个值），不依赖系统 mime 表。
		mimeType, ok = desktopDirectPlayContainerMIMEs[strings.ToLower(filepath.Ext(video.Path))]
	}
	if !ok {
		mimeType = fallbackVideoMIME(video.Path)
	}

	return &PreviewMedia{
		Path:        video.Path,
		DisplayName: video.Name,
		MIME:        mimeType,
		ModTime:     info.ModTime(),
	}, nil
}

func (s *VideoService) PreviewExternally(videoID uint) error {
	video, err := s.GetVideo(videoID)
	if err != nil {
		return err
	}
	return openWithDefaultFn(video.Path, false)
}

func previewMediaPath(videoID uint) string {
	return fmt.Sprintf("%s%d", previewMediaRoutePrefix, videoID)
}

func InlinePreviewMIME(path string) (string, bool) {
	return inlinePreviewMIME(path)
}

func inlinePreviewMIME(path string) (string, bool) {
	ext := strings.ToLower(filepath.Ext(path))
	mimeType, ok := inlinePreviewMIMEs[ext]
	return mimeType, ok
}

func fallbackVideoMIME(path string) string {
	ext := strings.ToLower(filepath.Ext(path))
	if mimeType := mime.TypeByExtension(ext); mimeType != "" {
		return mimeType
	}
	return "application/octet-stream"
}

// OpenPreviewMedia resolves and opens an immutable file handle under one path read admission.
func (s *VideoService) OpenPreviewMedia(ctx context.Context, id uint) (*PreviewMedia, *os.File, error) {
	release, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, nil, err
	}
	defer release()
	media, err := s.ResolvePreviewMedia(id)
	if err != nil {
		return nil, nil, err
	}
	file, err := os.Open(media.Path)
	if err != nil {
		return nil, nil, err
	}
	return media, file, nil
}
