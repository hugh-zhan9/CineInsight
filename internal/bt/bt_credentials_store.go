package bt

import (
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

const btMaxSecretBytes = 32768

type btFileSecretStore struct {
	scope   string
	baseDir string
}

// NewBTSystemSecretStore stores BT credentials in the application's own private
// local data directory instead of macOS Keychain, avoiding repeated system password prompts.
func NewBTSystemSecretStore(scope string) BTSecretStore {
	return btFileSecretStore{scope: scope}
}

func btValidScope(scope string) bool {
	if len(scope) != 64 {
		return false
	}
	for _, c := range scope {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func btValidRef(ref string) bool {
	if len(ref) != 54 || !strings.HasPrefix(ref, "ci-bt-") {
		return false
	}
	for _, c := range ref[6:] {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func (s btFileSecretStore) rootDir() (string, error) {
	if !btValidScope(s.scope) {
		return "", ErrBTCredentials
	}
	if s.baseDir != "" {
		return s.baseDir, nil
	}
	configDir, err := os.UserConfigDir()
	if err != nil || strings.TrimSpace(configDir) == "" {
		return "", ErrBTCredentials
	}
	return filepath.Join(configDir, "CineInsight", "bt-credentials"), nil
}

func (s btFileSecretStore) scopeDir() (string, error) {
	root, err := s.rootDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(root, s.scope), nil
}

func (s btFileSecretStore) TryLock() (func(), error) {
	root, err := s.rootDir()
	if err != nil {
		return nil, ErrBTCredentials
	}
	return (BTFileCredentialLock{Path: filepath.Join(root, s.scope+".lock")}).TryLock()
}

func (s btFileSecretStore) Put(ref string, data []byte) error {
	if !btValidRef(ref) || len(data) == 0 || len(data) > btMaxSecretBytes {
		return ErrBTCredentials
	}
	dir, err := s.scopeDir()
	if err != nil {
		return ErrBTCredentials
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return ErrBTCredentials
	}
	_ = os.Chmod(dir, 0700)

	tmp, err := os.CreateTemp(dir, ".tmp-*")
	if err != nil {
		return ErrBTCredentials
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
		return ErrBTCredentials
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return ErrBTCredentials
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return ErrBTCredentials
	}
	if err := tmp.Close(); err != nil {
		return ErrBTCredentials
	}

	target := filepath.Join(dir, ref)
	// Hard link atomically publishes the file and strictly fails if ref already exists.
	if err := os.Link(tmpPath, target); err != nil {
		return ErrBTCredentials
	}
	_ = os.Remove(tmpPath)
	cleanup = false
	return nil
}

func (s btFileSecretStore) Get(ref string) ([]byte, error) {
	if !btValidRef(ref) {
		return nil, ErrBTCredentials
	}
	dir, err := s.scopeDir()
	if err != nil {
		return nil, ErrBTCredentials
	}
	target := filepath.Join(dir, ref)
	info, err := os.Lstat(target)
	if err != nil || !info.Mode().IsRegular() || info.Size() == 0 || info.Size() > btMaxSecretBytes {
		return nil, ErrBTCredentials
	}
	raw, err := os.ReadFile(target)
	if err != nil || len(raw) == 0 || len(raw) > btMaxSecretBytes {
		return nil, ErrBTCredentials
	}
	return raw, nil
}

func (s btFileSecretStore) Delete(ref string) error {
	if !btValidRef(ref) {
		return ErrBTCredentials
	}
	dir, err := s.scopeDir()
	if err != nil {
		return ErrBTCredentials
	}
	err = os.Remove(filepath.Join(dir, ref))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return ErrBTCredentials
	}
	return nil
}

func (s btFileSecretStore) List() ([]string, error) {
	dir, err := s.scopeDir()
	if err != nil {
		return nil, ErrBTCredentials
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return []string{}, nil
		}
		return nil, ErrBTCredentials
	}
	out := make([]string, 0, len(entries))
	for _, entry := range entries {
		if entry.IsDir() || !btValidRef(entry.Name()) {
			continue
		}
		info, statErr := os.Lstat(filepath.Join(dir, entry.Name()))
		if statErr != nil || !info.Mode().IsRegular() {
			continue
		}
		out = append(out, entry.Name())
	}
	sort.Strings(out)
	return out, nil
}
