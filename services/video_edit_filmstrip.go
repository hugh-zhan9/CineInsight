package services

import (
	"bytes"
	"context"
	"encoding/base64"
	"fmt"
	"image"
	"image/draw"
	"image/jpeg"
	"io"
	"math"
	"os"
	"strconv"
	"strings"
)

type EditFilmstrip struct {
	SourceVersion string              `json:"source_version"`
	TileWidth     int                 `json:"tile_width"`
	TileHeight    int                 `json:"tile_height"`
	Exact         bool                `json:"exact"`
	Frames        []EditFramePosition `json:"frames"`
	ImageBase64   string              `json:"image_base64"`
}

func (s *VideoEditService) Filmstrip(ctx context.Context, videoID uint, start, end int64, count, width int) (*EditFilmstrip, error) {
	if start < 0 || end <= start || count < 1 || count > 40 || width < 64 || width > 320 {
		return nil, editError("invalid_filmstrip", "胶片参数无效")
	}
	if err := s.cropSourceSlot.Acquire(ctx); err != nil {
		return nil, err
	}
	defer s.cropSourceSlot.Release()
	sc, err := s.editFrameSource(ctx, videoID)
	if err != nil {
		return nil, err
	}
	w, h := editDisplaySize(sc.probe.Video)
	if w == 0 || end > sc.probe.DurationMS {
		return nil, editError("invalid_filmstrip", "胶片窗口或画面尺寸无效")
	}
	height := max(2, 2*int(math.Round(float64(width*h)/float64(2*w))))
	if height*width*count > 32<<20 {
		return nil, editError("invalid_filmstrip", "胶片画面过大")
	}
	binary, err := s.findFFmpeg()
	if err != nil {
		return nil, err
	}
	strip := &EditFilmstrip{SourceVersion: editCropSourceVersion(sc.size, sc.modTimeNS), TileWidth: width, TileHeight: height, Exact: end-start <= 10000}
	args := func(at int64) []string {
		return []string{"-nostdin", "-v", "error", "-threads", "2", "-filter_threads", "1", "-ss", editSeconds(at), "-i", sc.path, "-map", fmt.Sprintf("0:%d", sc.probe.Video.Index), "-vf", fmt.Sprintf("scale=%d:%d,setsar=1", width, height), "-threads", "1", "-c:v", "mjpeg", "-q:v", "3", "-fps_mode", "passthrough"}
	}
	canvas := image.NewRGBA(image.Rect(0, 0, width*count, height))
	add := func(r io.Reader, ms int64) error {
		img, err := jpeg.Decode(r)
		if err != nil || img.Bounds().Dx() != width || img.Bounds().Dy() != height {
			return editError("frame_unavailable", "胶片帧解码失败")
		}
		x := len(strip.Frames) * width
		draw.Draw(canvas, image.Rect(x, 0, x+width, height), img, image.Point{}, draw.Src)
		strip.Frames = append(strip.Frames, EditFramePosition{AtMS: ms})
		return nil
	}
	if strip.Exact {
		// tee 将同一批 MJPEG 包写入临时文件并输出每包的 PTS、长度，只解压选中的格子。
		file, err := os.CreateTemp("", "video-edit-*.mjpg")
		if err != nil {
			return nil, err
		}
		defer os.Remove(file.Name())
		defer file.Close()
		cmd := append(args(start), "-y", "-t", editSeconds(end-start), "-enc_time_base", "1:1000000", "-f", "tee", "[f=mjpeg]"+file.Name()+"|[f=framecrc]pipe:1")
		raw, _, err := s.runOutput(ctx, binary, cmd)
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		if err != nil {
			return nil, editError("frame_unavailable", "胶片读取失败")
		}
		stat, err := file.Stat()
		if err != nil {
			return nil, err
		}
		packets, err := filmstripPackets(raw, stat.Size())
		if err != nil {
			return nil, err
		}
		n := min(count, len(packets))
		for i := 0; i < n; i++ {
			p := packets[i*(len(packets)-1)/max(n-1, 1)]
			if err := add(io.NewSectionReader(file, p.offset, p.size), start+p.pts/1000); err != nil {
				return nil, err
			}
		}
	} else {
		for i := 0; i < count; i++ {
			at := start + (end-start)*int64(i)/int64(count)
			raw, _, err := s.runOutput(ctx, binary, append(args(at), "-frames:v", "1", "-f", "mjpeg", "pipe:1"))
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			if err != nil {
				return nil, editError("frame_unavailable", "胶片定位失败")
			}
			if raw != "" {
				if err := add(strings.NewReader(raw), at); err != nil {
					return nil, err
				}
			}
		}
	}
	if len(strip.Frames) == 0 {
		return nil, editError("frame_unavailable", "窗口内没有实际帧")
	}
	current, err := editSourceFileInfo(sc.path)
	if err != nil || !os.SameFile(current, sc.fileInfo) || current.Size() != sc.size || current.ModTime().UnixNano() != sc.modTimeNS {
		return nil, editError("source_changed", "胶片读取期间来源发生变化")
	}
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, canvas.SubImage(image.Rect(0, 0, len(strip.Frames)*width, height)), &jpeg.Options{Quality: 88}); err != nil {
		return nil, err
	}
	strip.ImageBase64 = base64.StdEncoding.EncodeToString(buf.Bytes())
	return strip, nil
}

type filmstripPacket struct{ offset, size, pts int64 }

func filmstripPackets(raw string, total int64) ([]filmstripPacket, error) {
	invalid := editError("frame_unavailable", "胶片帧与时间戳不一致")
	if !strings.Contains(raw, "#tb 0: 1/1000000\n") {
		return nil, invalid
	}
	var packets []filmstripPacket
	var offset int64
	for _, line := range strings.Split(raw, "\n") {
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		parts := strings.Split(line, ",")
		if len(parts) < 6 {
			return nil, invalid
		}
		pts, e := strconv.ParseInt(strings.TrimSpace(parts[2]), 10, 64)
		size, err := strconv.ParseInt(strings.TrimSpace(parts[4]), 10, 64)
		if e != nil || err != nil || size <= 0 || size > total-offset {
			return nil, invalid
		}
		packets = append(packets, filmstripPacket{offset, size, pts})
		offset += size
	}
	if offset != total {
		return nil, invalid
	}
	return packets, nil
}
