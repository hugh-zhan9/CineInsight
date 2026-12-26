package bt

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBTFileSecretStoreLifecycleAndValidation(t *testing.T) {
	scope := strings.Repeat("a", 64)
	refA := "ci-bt-" + strings.Repeat("0", 48)
	refB := "ci-bt-" + strings.Repeat("1", 48)
	baseDir := filepath.Join(t.TempDir(), "bt-credentials")
	store := btFileSecretStore{scope: scope, baseDir: baseDir}

	list, err := store.List()
	if err != nil || len(list) != 0 {
		t.Fatalf("empty List() = (%v, %v), want empty slice", list, err)
	}

	payload := []byte(`{"ProwlarrKey":"k1","QBPassword":"p1"}`)
	if err := store.Put(refA, payload); err != nil {
		t.Fatalf("Put(refA) failed: %v", err)
	}
	// Immutable reference: duplicate Put must fail.
	if err := store.Put(refA, []byte(`{"ProwlarrKey":"k2"}`)); err == nil {
		t.Fatal("duplicate Put(refA) succeeded, want error")
	}
	got, err := store.Get(refA)
	if err != nil || !bytes.Equal(got, payload) {
		t.Fatalf("Get(refA) = (%q, %v), want %q", got, err, payload)
	}

	// Verify file permissions are private (0600) and directory is 0700.
	dirInfo, err := os.Stat(filepath.Join(baseDir, scope))
	if err != nil {
		t.Fatalf("stat scope dir: %v", err)
	}
	if perm := dirInfo.Mode().Perm(); perm != 0700 {
		t.Fatalf("scope dir perm = %o, want 0700", perm)
	}
	fileInfo, err := os.Stat(filepath.Join(baseDir, scope, refA))
	if err != nil {
		t.Fatalf("stat secret file: %v", err)
	}
	if perm := fileInfo.Mode().Perm(); perm != 0600 {
		t.Fatalf("secret file perm = %o, want 0600", perm)
	}

	// Foreign/malformed files and symlinks must be ignored by List and rejected by Get.
	if err := os.WriteFile(filepath.Join(baseDir, scope, "foreign-account"), []byte("x"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(baseDir, scope, refA), filepath.Join(baseDir, scope, refB)); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Get(refB); err == nil {
		t.Fatal("Get(symlink) succeeded, want error")
	}
	list, err = store.List()
	if err != nil || len(list) != 1 || list[0] != refA {
		t.Fatalf("List() = (%v, %v), want [%s]", list, err, refA)
	}

	if err := store.Delete(refA); err != nil {
		t.Fatalf("Delete(refA) failed: %v", err)
	}
	if err := store.Delete(refA); err != nil {
		t.Fatalf("second Delete(refA) failed: %v", err)
	}
	if _, err := store.Get(refA); err == nil {
		t.Fatal("Get(deleted refA) succeeded, want error")
	}

	// Invalid scope / ref / oversized data rejected.
	if err := (btFileSecretStore{scope: "bad", baseDir: baseDir}).Put(refA, payload); err == nil {
		t.Fatal("Put with invalid scope succeeded")
	}
	if err := store.Put("bad-ref", payload); err == nil {
		t.Fatal("Put with invalid ref succeeded")
	}
	if err := store.Put(refA, make([]byte, btMaxSecretBytes+1)); err == nil {
		t.Fatal("Put with oversized payload succeeded")
	}

	// Lock acquires and releases cleanly.
	unlock, err := store.TryLock()
	if err != nil {
		t.Fatalf("TryLock failed: %v", err)
	}
	if _, busyErr := store.TryLock(); busyErr != ErrBTCredentialsBusy {
		t.Fatalf("second TryLock err = %v, want ErrBTCredentialsBusy", busyErr)
	}
	unlock()
}
