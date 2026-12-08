package services

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/hex"
	"encoding/pem"
	"errors"
	"fmt"
	"math/big"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	IOSViewerPort = 18445

	iosTokenFileName = "ios-viewer.key"
	iosCertFileName  = "ios-viewer.crt"
	iosKeyFileName   = "ios-viewer.pem"
)

// IOSIdentity holds the persisted pairing credentials and self-signed TLS
// identity for CineInsight's dedicated iOS client server.
type IOSIdentity struct {
	Key               string
	CertPath          string
	KeyPath           string
	TokenPath         string
	FingerprintSHA256 string
}

// IOSPairingInfo is returned to the desktop settings UI for pairing an iOS device.
type IOSPairingInfo struct {
	Enabled     bool     `json:"enabled"`
	Running     bool     `json:"running"`
	Port        int      `json:"port"`
	Host        string   `json:"host"`
	LANHosts    []string `json:"lan_hosts"`
	ServerName  string   `json:"server_name"`
	Fingerprint string   `json:"fingerprint"`
	PairingURI  string   `json:"pairing_uri"`
	QRCode      string   `json:"qr_code"`
	PINSet      bool     `json:"pin_set"`
	Error       string   `json:"error,omitempty"`
}

var iosIdentityMu sync.Mutex

// EnsureIOSIdentity loads an existing valid iOS pairing identity from dataDir,
// or generates and atomically persists a new one if any file is missing or invalid.
func EnsureIOSIdentity(dataDir string) (*IOSIdentity, error) {
	if strings.TrimSpace(dataDir) == "" {
		return nil, errors.New("iOS 身份目录无效")
	}
	iosIdentityMu.Lock()
	defer iosIdentityMu.Unlock()

	if existing, ok := loadValidIOSIdentityLocked(dataDir); ok {
		return existing, nil
	}
	return generateAndPersistIOSIdentityLocked(dataDir)
}

// ResetIOSIdentity atomically replaces all three iOS pairing identity files
// with freshly generated credentials.
func ResetIOSIdentity(dataDir string) (*IOSIdentity, error) {
	if strings.TrimSpace(dataDir) == "" {
		return nil, errors.New("iOS 身份目录无效")
	}
	iosIdentityMu.Lock()
	defer iosIdentityMu.Unlock()

	return generateAndPersistIOSIdentityLocked(dataDir)
}

func loadValidIOSIdentityLocked(dataDir string) (*IOSIdentity, bool) {
	tokenPath := filepath.Join(dataDir, iosTokenFileName)
	certPath := filepath.Join(dataDir, iosCertFileName)
	keyPath := filepath.Join(dataDir, iosKeyFileName)

	rawToken, err := os.ReadFile(tokenPath)
	if err != nil {
		return nil, false
	}
	token := strings.TrimSpace(string(rawToken))
	if !isValidHexToken64(token) {
		return nil, false
	}

	tlsCert, err := tls.LoadX509KeyPair(certPath, keyPath)
	if err != nil || len(tlsCert.Certificate) == 0 {
		return nil, false
	}
	leaf, err := x509.ParseCertificate(tlsCert.Certificate[0])
	if err != nil {
		return nil, false
	}
	now := time.Now()
	if now.After(leaf.NotAfter) {
		return nil, false
	}

	sum := sha256.Sum256(leaf.Raw)
	return &IOSIdentity{
		Key:               token,
		CertPath:          certPath,
		KeyPath:           keyPath,
		TokenPath:         tokenPath,
		FingerprintSHA256: hex.EncodeToString(sum[:]),
	}, true
}

func isValidHexToken64(token string) bool {
	if len(token) != 64 {
		return false
	}
	decoded, err := hex.DecodeString(token)
	return err == nil && len(decoded) == 32
}

func generateAndPersistIOSIdentityLocked(dataDir string) (*IOSIdentity, error) {
	if err := os.MkdirAll(dataDir, 0755); err != nil {
		return nil, fmt.Errorf("创建 iOS 身份目录失败: %w", err)
	}

	tokenBytes := make([]byte, 32)
	if _, err := rand.Read(tokenBytes); err != nil {
		return nil, fmt.Errorf("生成 iOS 配对令牌失败: %w", err)
	}
	token := hex.EncodeToString(tokenBytes)

	privKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, fmt.Errorf("生成 iOS TLS 私钥失败: %w", err)
	}

	serialLimit := new(big.Int).Lsh(big.NewInt(1), 128)
	serial, err := rand.Int(rand.Reader, serialLimit)
	if err != nil {
		return nil, fmt.Errorf("生成 iOS TLS 序列号失败: %w", err)
	}

	now := time.Now()
	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject: pkix.Name{
			CommonName: "CineInsight iOS Server",
		},
		NotBefore:             now.Add(-5 * time.Minute),
		NotAfter:              now.AddDate(10, 0, 0),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
	}

	derBytes, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &privKey.PublicKey, privKey)
	if err != nil {
		return nil, fmt.Errorf("签发 iOS 自签名证书失败: %w", err)
	}
	certPEM := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: derBytes})

	keyDER, err := x509.MarshalECPrivateKey(privKey)
	if err != nil {
		return nil, fmt.Errorf("编码 iOS TLS 私钥失败: %w", err)
	}
	keyPEM := pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: keyDER})

	tokenPath := filepath.Join(dataDir, iosTokenFileName)
	certPath := filepath.Join(dataDir, iosCertFileName)
	keyPath := filepath.Join(dataDir, iosKeyFileName)

	if err := atomicWriteFileMode0600(certPath, certPEM); err != nil {
		return nil, fmt.Errorf("写入 iOS 证书失败: %w", err)
	}
	if err := atomicWriteFileMode0600(keyPath, keyPEM); err != nil {
		return nil, fmt.Errorf("写入 iOS 私钥失败: %w", err)
	}
	if err := atomicWriteFileMode0600(tokenPath, []byte(token+"\n")); err != nil {
		return nil, fmt.Errorf("写入 iOS 配对令牌失败: %w", err)
	}

	sum := sha256.Sum256(derBytes)
	return &IOSIdentity{
		Key:               token,
		CertPath:          certPath,
		KeyPath:           keyPath,
		TokenPath:         tokenPath,
		FingerprintSHA256: hex.EncodeToString(sum[:]),
	}, nil
}

func atomicWriteFileMode0600(targetPath string, data []byte) error {
	dir := filepath.Dir(targetPath)
	tmp, err := os.CreateTemp(dir, ".ios-id-*.tmp")
	if err != nil {
		return err
	}
	tmpPath := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpPath)
		}
	}()

	if err := tmp.Chmod(0600); err != nil {
		_ = tmp.Close()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpPath, targetPath); err != nil {
		return err
	}
	cleanup = false
	return nil
}

// IOSPairingQRCodeDataURL encodes a pairing URI as a PNG data URL using the
// platform QR generator. Returns "" when QR generation is unsupported.
func IOSPairingQRCodeDataURL(uri string) (string, error) {
	uri = strings.TrimSpace(uri)
	if uri == "" {
		return "", errors.New("配对地址为空")
	}
	png, err := generateQRCodePNG(uri)
	if err != nil {
		return "", err
	}
	if len(png) == 0 {
		return "", nil
	}
	return "data:image/png;base64," + base64.StdEncoding.EncodeToString(png), nil
}

// BuildIOSPairingURI formats the pairing deep link scanned by the iOS client.
func BuildIOSPairingURI(host string, port int, token, fingerprint, serverName string) string {
	return fmt.Sprintf(
		"cineinsight-ios://pair?host=%s&port=%d&token=%s&fp=%s&name=%s",
		url.QueryEscape(strings.TrimSpace(host)),
		port,
		url.QueryEscape(strings.TrimSpace(token)),
		url.QueryEscape(strings.TrimSpace(fingerprint)),
		url.QueryEscape(strings.TrimSpace(serverName)),
	)
}
