package main

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"
	"video-master/internal/lan"
)

func TestParseServiceSubcommand(t *testing.T) {
	cases := []struct {
		name     string
		args     []string
		wantSub  string
		wantRest []string
		wantOK   bool
	}{
		{
			name:     "install with flags",
			args:     []string{"service", "install", "--data-dir", `C:\Users\demo\.CineInsight`, "--start"},
			wantSub:  "install",
			wantRest: []string{"--data-dir", `C:\Users\demo\.CineInsight`, "--start"},
			wantOK:   true,
		},
		{
			name:     "case insensitive status",
			args:     []string{"service", "STATUS"},
			wantSub:  "status",
			wantRest: []string{},
			wantOK:   true,
		},
		{
			name:   "missing subcommand",
			args:   []string{"service"},
			wantOK: true,
		},
		{
			name:   "regular flags",
			args:   []string{"--listen", "127.0.0.1:18090"},
			wantOK: false,
		},
		{
			name:   "empty",
			args:   nil,
			wantOK: false,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			sub, rest, ok := parseServiceSubcommand(tc.args)
			if ok != tc.wantOK || sub != tc.wantSub {
				t.Fatalf("got (%q, %v, %v), want (%q, %v, %v)", sub, rest, ok, tc.wantSub, tc.wantRest, tc.wantOK)
			}
			if tc.wantRest != nil && !reflect.DeepEqual(rest, tc.wantRest) {
				t.Fatalf("rest = %#v, want %#v", rest, tc.wantRest)
			}
		})
	}
}

func TestBuildWindowsServiceArgs(t *testing.T) {
	got := buildWindowsServiceArgs(serviceInstallOptions{
		DataDir:    `C:\Users\Alice Smith\.CineInsight`,
		ListenAddr: "0.0.0.0:18090",
		WebDir:     `C:\Program Files\CineInsight\web`,
		IOSPort:    18445,
	})
	want := []string{
		"--service",
		"--data-dir", `C:\Users\Alice Smith\.CineInsight`,
		"--listen", "0.0.0.0:18090",
		"--ios-port", "18445",
		"--web-dir", `C:\Program Files\CineInsight\web`,
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("buildWindowsServiceArgs() = %#v, want %#v", got, want)
	}

	defaults := buildWindowsServiceArgs(serviceInstallOptions{})
	wantDefaults := []string{
		"--service",
		"--listen", defaultServiceListenAddr,
		"--ios-port", "18445",
	}
	if lan.IOSViewerPort != 18445 {
		t.Fatalf("unexpected IOSViewerPort %d", lan.IOSViewerPort)
	}
	if !reflect.DeepEqual(defaults, wantDefaults) {
		t.Fatalf("default args = %#v, want %#v", defaults, wantDefaults)
	}

	disabledIOS := buildWindowsServiceArgs(serviceInstallOptions{IOSPort: -1})
	wantDisabled := []string{
		"--service",
		"--listen", defaultServiceListenAddr,
		"--ios-port", "-1",
	}
	if !reflect.DeepEqual(disabledIOS, wantDisabled) {
		t.Fatalf("disabled ios args = %#v, want %#v", disabledIOS, wantDisabled)
	}
}

func TestOpenServiceLogFileCreatesLogsDir(t *testing.T) {
	dataDir := filepath.Join(t.TempDir(), "data")
	f, err := openServiceLogFile(dataDir)
	if err != nil {
		t.Fatalf("openServiceLogFile failed: %v", err)
	}
	if _, err := f.WriteString("started\n"); err != nil {
		t.Fatal(err)
	}
	if err := f.Close(); err != nil {
		t.Fatal(err)
	}
	logPath := filepath.Join(dataDir, "logs", "cineinsightd.log")
	raw, err := os.ReadFile(logPath)
	if err != nil {
		t.Fatalf("expected log file at %s: %v", logPath, err)
	}
	if string(raw) != "started\n" {
		t.Fatalf("unexpected log content %q", string(raw))
	}
}
