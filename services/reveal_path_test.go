package services

import (
	"os/exec"
	"runtime"
	"testing"
)

func TestIsIgnorableRevealExitErrorForOS(t *testing.T) {
	exitWith := func(code string) error {
		if runtime.GOOS == "windows" {
			return exec.Command("cmd", "/c", "exit", code).Run()
		}
		return exec.Command("sh", "-c", "exit "+code).Run()
	}

	err1 := exitWith("1")
	if err1 == nil {
		t.Fatal("expected exit code 1 error")
	}
	if !isIgnorableRevealExitErrorForOS("windows", err1) {
		t.Fatalf("expected Windows explorer exit code 1 to be ignorable, err=%v", err1)
	}
	if isIgnorableRevealExitErrorForOS("darwin", err1) {
		t.Fatal("did not expect darwin exit code 1 to be ignored")
	}

	err2 := exitWith("2")
	if err2 == nil {
		t.Fatal("expected exit code 2 error")
	}
	if isIgnorableRevealExitErrorForOS("windows", err2) {
		t.Fatal("did not expect Windows exit code 2 to be ignored")
	}
	if isIgnorableRevealExitErrorForOS("windows", nil) {
		t.Fatal("nil error should return false")
	}
}
