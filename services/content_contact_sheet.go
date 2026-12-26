package services

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/draw"
	"image/jpeg"
	"math"
	"strings"
)

const (
	contentSheetGapPX           = 2
	contentSheetSoftMaxBytes    = 350 * 1024
	contentSheetHardMaxBytes    = 512 * 1024
	contentZoomFrameSoftBytes   = 350 * 1024
	contentZoomFrameDefaultW    = 768
	contentZoomFrameMaxW        = 960
	contentShortVideoCutoffMS   = 2 * 60 * 1000
	contentPortraitAspectCutoff = 0.85
)

// ContactSheetGridSpec 定义单张接触表拼图的网格与精确像素尺寸（对齐 512px 瓦片边界）。
type ContactSheetGridSpec struct {
	Cols     int
	Rows     int
	CellW    int
	CellH    int
	Gap      int
	CanvasW  int
	CanvasH  int
	Portrait bool
}

func (s ContactSheetGridSpec) Capacity() int {
	return s.Cols * s.Rows
}

// EstimatedOpenAIVisionTokens 返回 OpenAI high-detail 512px 瓦片公式的视觉 Token 估算值。
func (s ContactSheetGridSpec) EstimatedOpenAIVisionTokens() int {
	tilesX := (s.CanvasW + 511) / 512
	tilesY := (s.CanvasH + 511) / 512
	return 85 + 170*tilesX*tilesY
}

// ContactSheetGridSpecFor 按时长分档与横竖屏比例选择拼图几何规格：
//   - 短片 (<2m): 2x2，横屏 910x512（单格 454x255），竖屏 512x910（单格 255x454）
//   - 中/长片 (>=2m): 3x3，横屏 1024x574（单格 340x190），竖屏 574x1024（单格 190x340）
func ContactSheetGridSpecFor(durationMS int64, aspect float64) ContactSheetGridSpec {
	portrait := aspect > 0 && aspect < contentPortraitAspectCutoff
	if durationMS < contentShortVideoCutoffMS {
		if portrait {
			return ContactSheetGridSpec{Cols: 2, Rows: 2, CellW: 255, CellH: 454, Gap: contentSheetGapPX, CanvasW: 512, CanvasH: 910, Portrait: true}
		}
		return ContactSheetGridSpec{Cols: 2, Rows: 2, CellW: 454, CellH: 255, Gap: contentSheetGapPX, CanvasW: 910, CanvasH: 512, Portrait: false}
	}
	if portrait {
		return ContactSheetGridSpec{Cols: 3, Rows: 3, CellW: 190, CellH: 340, Gap: contentSheetGapPX, CanvasW: 574, CanvasH: 1024, Portrait: true}
	}
	return ContactSheetGridSpec{Cols: 3, Rows: 3, CellW: 340, CellH: 190, Gap: contentSheetGapPX, CanvasW: 1024, CanvasH: 574, Portrait: false}
}

// ContactSheetCell 是单张接触表中的一个输入帧。
type ContactSheetCell struct {
	CellIndex int
	AtMS      int64
	Image     image.Image
}

// ContactSheetCellMeta 是写入提示词的格位-毫秒精确映射项（不包含 EMPTY 空格）。
type ContactSheetCellMeta struct {
	Cell int    `json:"cell"`
	MS   int64  `json:"ms"`
	TS   string `json:"ts"`
}

// BuiltContactSheet 是仅驻留内存的一张 Contact Sheet JPEG 及格位映射。
type BuiltContactSheet struct {
	Spec  ContactSheetGridSpec
	Cells []ContactSheetCellMeta
	JPEG  []byte
}

// formatContentTimestamp 把毫秒格式化为 MM:SS（<1h）或 H:MM:SS（>=1h）。
func formatContentTimestamp(ms int64, longVideo bool) string {
	if ms < 0 {
		ms = 0
	}
	totalSec := ms / 1000
	hours := totalSec / 3600
	minutes := (totalSec % 3600) / 60
	seconds := totalSec % 60
	if longVideo || hours > 0 {
		return fmt.Sprintf("%d:%02d:%02d", hours, minutes, seconds)
	}
	return fmt.Sprintf("%02d:%02d", minutes, seconds)
}

// BuildContactSheet 在纯 Go 内存中将最多 spec.Capacity() 帧合成为带 #k mm:ss 角标的接触表 JPEG。
// 尾部不足一整格时填纯黑并印制居中灰字 EMPTY；输出 JPEG 上限严格 <= 512 KiB。
func BuildContactSheet(spec ContactSheetGridSpec, cells []ContactSheetCell, longVideo bool) (BuiltContactSheet, error) {
	if spec.Cols <= 0 || spec.Rows <= 0 || spec.CellW <= 0 || spec.CellH <= 0 || spec.CanvasW <= 0 || spec.CanvasH <= 0 {
		return BuiltContactSheet{}, fmt.Errorf("invalid contact sheet spec: %+v", spec)
	}
	capCells := spec.Capacity()
	if len(cells) == 0 || len(cells) > capCells {
		return BuiltContactSheet{}, fmt.Errorf("contact sheet cell count %d out of range [1, %d]", len(cells), capCells)
	}

	canvas := image.NewRGBA(image.Rect(0, 0, spec.CanvasW, spec.CanvasH))
	draw.Draw(canvas, canvas.Bounds(), &image.Uniform{C: color.RGBA{R: 0x11, G: 0x11, B: 0x11, A: 0xFF}}, image.Point{}, draw.Src)

	metas := make([]ContactSheetCellMeta, 0, len(cells))
	black := &image.Uniform{C: color.RGBA{R: 0, G: 0, B: 0, A: 0xFF}}
	emptyFG := color.RGBA{R: 0x88, G: 0x88, B: 0x88, A: 0xFF}

	for slot := 0; slot < capCells; slot++ {
		col := slot % spec.Cols
		row := slot / spec.Cols
		x0 := col * (spec.CellW + spec.Gap)
		y0 := row * (spec.CellH + spec.Gap)
		cellRect := image.Rect(x0, y0, x0+spec.CellW, y0+spec.CellH)
		draw.Draw(canvas, cellRect, black, image.Point{}, draw.Src)

		if slot >= len(cells) {
			const label = "EMPTY"
			tw, th := bitmapTextSize(label, 2)
			drawBitmapText(canvas, x0+(spec.CellW-tw)/2, y0+(spec.CellH-th)/2, label, emptyFG, 2)
			continue
		}

		cell := cells[slot]
		if cell.Image == nil {
			return BuiltContactSheet{}, fmt.Errorf("contact sheet cell %d image is nil", slot+1)
		}
		fitted := scaleFitImage(cell.Image, spec.CellW, spec.CellH)
		fw, fh := fitted.Bounds().Dx(), fitted.Bounds().Dy()
		offsetX := x0 + (spec.CellW-fw)/2
		offsetY := y0 + (spec.CellH-fh)/2
		draw.Draw(canvas, image.Rect(offsetX, offsetY, offsetX+fw, offsetY+fh), fitted, image.Point{}, draw.Src)

		cellNum := cell.CellIndex
		if cellNum <= 0 {
			cellNum = slot + 1
		}
		ts := formatContentTimestamp(cell.AtMS, longVideo)
		badge := fmt.Sprintf("#%d %s", cellNum, ts)
		drawTimestampBadge(canvas, x0, y0, badge)
		metas = append(metas, ContactSheetCellMeta{Cell: cellNum, MS: cell.AtMS, TS: ts})
	}

	encoded, err := encodeBoundedJPEG(canvas, 78, 65, 50, contentSheetSoftMaxBytes, contentSheetHardMaxBytes)
	if err != nil {
		return BuiltContactSheet{}, err
	}
	return BuiltContactSheet{Spec: spec, Cells: metas, JPEG: encoded}, nil
}

// encodeZoomFrameJPEG 将独立高清补帧缩放至 maxWidth（保持比例）、叠印时间戳角标并有界编码 JPEG。
func encodeZoomFrameJPEG(src image.Image, atMS int64, longVideo bool, maxWidth int) ([]byte, error) {
	if src == nil {
		return nil, fmt.Errorf("zoom frame image is nil")
	}
	if maxWidth <= 0 {
		maxWidth = contentZoomFrameDefaultW
	}
	if maxWidth > contentZoomFrameMaxW {
		maxWidth = contentZoomFrameMaxW
	}
	bounds := src.Bounds()
	srcW, srcH := bounds.Dx(), bounds.Dy()
	if srcW <= 0 || srcH <= 0 {
		return nil, fmt.Errorf("invalid zoom frame dimensions %dx%d", srcW, srcH)
	}
	targetW, targetH := srcW, srcH
	if maxDim := max(srcW, srcH); maxDim > maxWidth {
		scale := float64(maxWidth) / float64(maxDim)
		targetW = max(1, int(math.Round(float64(srcW)*scale)))
		targetH = max(1, int(math.Round(float64(srcH)*scale)))
	}
	dst := scaleImageBilinear(src, targetW, targetH)
	drawTimestampBadge(dst, 0, 0, formatContentTimestamp(atMS, longVideo))
	return encodeBoundedJPEG(dst, 82, 68, 52, contentZoomFrameSoftBytes, contentZoomFrameSoftBytes)
}

func encodeBoundedJPEG(img image.Image, qPrimary, qSecondary, qFallback, softLimit, hardLimit int) ([]byte, error) {
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: qPrimary}); err != nil {
		return nil, err
	}
	if buf.Len() <= softLimit {
		return bytes.Clone(buf.Bytes()), nil
	}
	buf.Reset()
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: qSecondary}); err != nil {
		return nil, err
	}
	if buf.Len() <= hardLimit {
		return bytes.Clone(buf.Bytes()), nil
	}
	buf.Reset()
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: qFallback}); err != nil {
		return nil, err
	}
	if buf.Len() > hardLimit {
		return nil, fmt.Errorf("encoded jpeg size %d exceeds hard limit %d", buf.Len(), hardLimit)
	}
	return bytes.Clone(buf.Bytes()), nil
}

// scaleFitImage 等比缩放 src 以完全落入 maxW x maxH 内（绝不拉伸变形）。
func scaleFitImage(src image.Image, maxW, maxH int) *image.RGBA {
	b := src.Bounds()
	srcW, srcH := b.Dx(), b.Dy()
	if srcW <= 0 || srcH <= 0 {
		return image.NewRGBA(image.Rect(0, 0, 1, 1))
	}
	scale := math.Min(float64(maxW)/float64(srcW), float64(maxH)/float64(srcH))
	dstW := max(1, min(maxW, int(math.Round(float64(srcW)*scale))))
	dstH := max(1, min(maxH, int(math.Round(float64(srcH)*scale))))
	return scaleImageBilinear(src, dstW, dstH)
}

// scaleImageBilinear 使用纯 Go 双线性插值将任意 image.Image 缩放到目标 RGBA。
func scaleImageBilinear(src image.Image, dstW, dstH int) *image.RGBA {
	sb := src.Bounds()
	srcW, srcH := sb.Dx(), sb.Dy()
	dst := image.NewRGBA(image.Rect(0, 0, dstW, dstH))
	if srcW <= 0 || srcH <= 0 || dstW <= 0 || dstH <= 0 {
		return dst
	}
	if srcW == dstW && srcH == dstH {
		draw.Draw(dst, dst.Bounds(), src, sb.Min, draw.Src)
		return dst
	}
	// 先展开为连续 RGBA 缓冲，避免循环中重复做 interface 颜色转换。
	rgbaSrc, ok := src.(*image.RGBA)
	if !ok || sb.Min.X != 0 || sb.Min.Y != 0 {
		rgbaSrc = image.NewRGBA(image.Rect(0, 0, srcW, srcH))
		draw.Draw(rgbaSrc, rgbaSrc.Bounds(), src, sb.Min, draw.Src)
	}
	xScale := float64(srcW) / float64(dstW)
	yScale := float64(srcH) / float64(dstH)
	for dy := 0; dy < dstH; dy++ {
		sy := (float64(dy)+0.5)*yScale - 0.5
		if sy < 0 {
			sy = 0
		}
		y0 := int(sy)
		y1 := min(y0+1, srcH-1)
		fy := sy - float64(y0)
		wy0, wy1 := 1.0-fy, fy
		row0 := y0 * rgbaSrc.Stride
		row1 := y1 * rgbaSrc.Stride
		dRow := dy * dst.Stride
		for dx := 0; dx < dstW; dx++ {
			sx := (float64(dx)+0.5)*xScale - 0.5
			if sx < 0 {
				sx = 0
			}
			x0 := int(sx)
			x1 := min(x0+1, srcW-1)
			fx := sx - float64(x0)
			wx0, wx1 := 1.0-fx, fx

			i00 := row0 + x0*4
			i10 := row0 + x1*4
			i01 := row1 + x0*4
			i11 := row1 + x1*4

			w00 := wx0 * wy0
			w10 := wx1 * wy0
			w01 := wx0 * wy1
			w11 := wx1 * wy1

			di := dRow + dx*4
			dst.Pix[di+0] = uint8(float64(rgbaSrc.Pix[i00+0])*w00 + float64(rgbaSrc.Pix[i10+0])*w10 + float64(rgbaSrc.Pix[i01+0])*w01 + float64(rgbaSrc.Pix[i11+0])*w11 + 0.5)
			dst.Pix[di+1] = uint8(float64(rgbaSrc.Pix[i00+1])*w00 + float64(rgbaSrc.Pix[i10+1])*w10 + float64(rgbaSrc.Pix[i01+1])*w01 + float64(rgbaSrc.Pix[i11+1])*w11 + 0.5)
			dst.Pix[di+2] = uint8(float64(rgbaSrc.Pix[i00+2])*w00 + float64(rgbaSrc.Pix[i10+2])*w10 + float64(rgbaSrc.Pix[i01+2])*w01 + float64(rgbaSrc.Pix[i11+2])*w11 + 0.5)
			dst.Pix[di+3] = 0xFF
		}
	}
	return dst
}

// 5x7 纯 Go ASCII 点阵字模（每行 5 bit，MSB 在左），零字体文件依赖。
var bitmapFont5x7 = map[rune][7]uint8{
	'0': {0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E},
	'1': {0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E},
	'2': {0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F},
	'3': {0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E},
	'4': {0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02},
	'5': {0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E},
	'6': {0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E},
	'7': {0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08},
	'8': {0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E},
	'9': {0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C},
	':': {0x00, 0x04, 0x04, 0x00, 0x04, 0x04, 0x00},
	'#': {0x0A, 0x0A, 0x1F, 0x0A, 0x1F, 0x0A, 0x0A},
	' ': {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00},
	'A': {0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11},
	'B': {0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E},
	'C': {0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E},
	'D': {0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C},
	'E': {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F},
	'F': {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10},
	'G': {0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F},
	'H': {0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11},
	'I': {0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E},
	'J': {0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C},
	'K': {0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11},
	'L': {0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F},
	'M': {0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11},
	'N': {0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11},
	'O': {0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E},
	'P': {0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10},
	'Q': {0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D},
	'R': {0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11},
	'S': {0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E},
	'T': {0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04},
	'U': {0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E},
	'V': {0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04},
	'W': {0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11},
	'X': {0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11},
	'Y': {0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04},
	'Z': {0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F},
}

func bitmapTextSize(text string, scale int) (int, int) {
	if len(text) == 0 || scale <= 0 {
		return 0, 0
	}
	charW := 5 * scale
	charGap := scale
	n := len([]rune(text))
	return n*charW + (n-1)*charGap, 7 * scale
}

func drawTimestampBadge(dst *image.RGBA, originX, originY int, label string) {
	const (
		margin = 4
		pad    = 4
		scale  = 2
	)
	label = strings.ToUpper(label)
	tw, th := bitmapTextSize(label, scale)
	if tw == 0 || th == 0 {
		return
	}
	bx0 := originX + margin
	by0 := originY + margin
	bx1 := min(dst.Bounds().Max.X, bx0+tw+pad*2)
	by1 := min(dst.Bounds().Max.Y, by0+th+pad*2)
	// 半透明黑底胶囊 rgba(0, 0, 0, 196) 混合（覆盖亮暗画面均清晰可读）。
	const alpha = 196
	const invAlpha = 255 - alpha
	for y := max(dst.Bounds().Min.Y, by0); y < by1; y++ {
		row := y * dst.Stride
		for x := max(dst.Bounds().Min.X, bx0); x < bx1; x++ {
			i := row + x*4
			dst.Pix[i+0] = uint8((int(dst.Pix[i+0]) * invAlpha) / 255)
			dst.Pix[i+1] = uint8((int(dst.Pix[i+1]) * invAlpha) / 255)
			dst.Pix[i+2] = uint8((int(dst.Pix[i+2]) * invAlpha) / 255)
			dst.Pix[i+3] = 0xFF
		}
	}
	drawBitmapText(dst, bx0+pad, by0+pad, label, color.RGBA{R: 0xFF, G: 0xFF, B: 0xFF, A: 0xFF}, scale)
}

func drawBitmapText(dst *image.RGBA, startX, startY int, text string, fg color.RGBA, scale int) {
	if scale <= 0 {
		return
	}
	bounds := dst.Bounds()
	cursorX := startX
	for _, r := range strings.ToUpper(text) {
		glyph, ok := bitmapFont5x7[r]
		if !ok {
			glyph = bitmapFont5x7[' ']
		}
		for gy := 0; gy < 7; gy++ {
			rowBits := glyph[gy]
			for gx := 0; gx < 5; gx++ {
				if rowBits&(1<<uint(4-gx)) == 0 {
					continue
				}
				px0 := cursorX + gx*scale
				py0 := startY + gy*scale
				for dy := 0; dy < scale; dy++ {
					py := py0 + dy
					if py < bounds.Min.Y || py >= bounds.Max.Y {
						continue
					}
					for dx := 0; dx < scale; dx++ {
						px := px0 + dx
						if px < bounds.Min.X || px >= bounds.Max.X {
							continue
						}
						dst.SetRGBA(px, py, fg)
					}
				}
			}
		}
		cursorX += 5*scale + scale
	}
}
