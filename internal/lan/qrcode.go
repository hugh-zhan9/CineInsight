package lan

import (
	"encoding/base64"
	"errors"
)

// QRCodeDataURL encodes payload as a PNG data URL using GenerateQRCodePNG.
// Returns "" when QR generation is unsupported on the current platform/build.
func QRCodeDataURL(payload string) (string, error) {
	if payload == "" {
		return "", errors.New("二维码内容为空")
	}
	png, err := GenerateQRCodePNG(payload)
	if err != nil {
		return "", err
	}
	if len(png) == 0 {
		return "", nil
	}
	return "data:image/png;base64," + base64.StdEncoding.EncodeToString(png), nil
}
