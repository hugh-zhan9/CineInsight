package lan

import (
	"bytes"
	"encoding/base64"
	"image/png"
	"net/url"
	"os"
	"runtime"
	"strings"
	"testing"
)

func TestIOSIdentityEnsureAndReset(t *testing.T) {
	if _, err := EnsureIOSIdentity("   "); err == nil {
		t.Fatal("expected error for blank dataDir")
	}
	if _, err := ResetIOSIdentity(""); err == nil {
		t.Fatal("expected error for empty dataDir")
	}

	dir := t.TempDir()
	id1, err := EnsureIOSIdentity(dir)
	if err != nil {
		t.Fatalf("EnsureIOSIdentity failed: %v", err)
	}
	if len(id1.Key) != 64 || len(id1.FingerprintSHA256) != 64 {
		t.Fatalf("unexpected lengths: key=%d fp=%d", len(id1.Key), len(id1.FingerprintSHA256))
	}
	for _, p := range []string{id1.TokenPath, id1.CertPath, id1.KeyPath} {
		info, err := os.Stat(p)
		if err != nil {
			t.Fatalf("stat %s: %v", p, err)
		}
		if perm := info.Mode().Perm(); perm != 0600 {
			t.Fatalf("%s mode=%o, want 0600", p, perm)
		}
	}

	id2, err := EnsureIOSIdentity(dir)
	if err != nil {
		t.Fatalf("second EnsureIOSIdentity failed: %v", err)
	}
	if id2.Key != id1.Key || id2.FingerprintSHA256 != id1.FingerprintSHA256 {
		t.Fatalf("EnsureIOSIdentity regenerated existing credentials")
	}

	id3, err := ResetIOSIdentity(dir)
	if err != nil {
		t.Fatalf("ResetIOSIdentity failed: %v", err)
	}
	if id3.Key == id1.Key || id3.FingerprintSHA256 == id1.FingerprintSHA256 {
		t.Fatalf("ResetIOSIdentity did not rotate credentials")
	}
}

func TestBuildIOSPairingURIAndQRCode(t *testing.T) {
	uri := BuildIOSPairingURI(" 192.168.1.10 ", IOSViewerPort, "tok123", "fp456", "My Mac & Studio")
	if !strings.HasPrefix(uri, "cineinsight-ios://pair?") {
		t.Fatalf("unexpected scheme/host: %s", uri)
	}
	parsed, err := url.Parse(uri)
	if err != nil {
		t.Fatalf("url.Parse(%q): %v", uri, err)
	}
	q := parsed.Query()
	if q.Get("host") != "192.168.1.10" || q.Get("port") != "18445" || q.Get("token") != "tok123" || q.Get("fp") != "fp456" || q.Get("name") != "My Mac & Studio" {
		t.Fatalf("unexpected query params: %v", q)
	}

	if _, err := IOSPairingQRCodeDataURL("   "); err == nil {
		t.Fatal("expected error for blank pairing URI")
	}
	if _, err := QRCodeDataURL(""); err == nil {
		t.Fatal("expected error for empty payload")
	}

	dataURL, err := IOSPairingQRCodeDataURL(uri)
	if err != nil {
		t.Fatalf("IOSPairingQRCodeDataURL failed: %v", err)
	}
	if runtime.GOOS == "darwin" && cgoEnabledForTest && dataURL == "" {
		t.Fatal("darwin + cgo should generate QR code data URL")
	}
	if dataURL != "" {
		const prefix = "data:image/png;base64,"
		if !strings.HasPrefix(dataURL, prefix) {
			t.Fatalf("unexpected data URL prefix: %.40s", dataURL)
		}
		raw, err := base64.StdEncoding.DecodeString(dataURL[len(prefix):])
		if err != nil {
			t.Fatalf("base64 decode: %v", err)
		}
		img, err := png.Decode(bytes.NewReader(raw))
		if err != nil {
			t.Fatalf("png.Decode: %v", err)
		}
		if img.Bounds().Dx() < 100 || img.Bounds().Dx() != img.Bounds().Dy() {
			t.Fatalf("unexpected QR dimensions: %v", img.Bounds())
		}
	}
}
