package lan

import (
	"bytes"
	"strings"
	"sync"
	"testing"
)

func TestEncodeDNSTXTRecord(t *testing.T) {
	maxEntry := strings.Repeat("a", 255)
	for _, tc := range []struct {
		entries []string
		want    []byte
	}{
		{nil, []byte{0}},
		{[]string{"a", "中"}, []byte("\x01a\x03中")},
		{[]string{maxEntry}, []byte("\xff" + maxEntry)},
	} {
		got, err := EncodeDNSTXTRecord(tc.entries)
		if err != nil || !bytes.Equal(got, tc.want) {
			t.Errorf("EncodeDNSTXTRecord(%q) = %q, %v, want %q", tc.entries, got, err, tc.want)
		}
	}
	for _, invalid := range []string{"", maxEntry + "a"} {
		if _, err := EncodeDNSTXTRecord([]string{"v=1", invalid}); err == nil {
			t.Errorf("accepted TXT entry of length %d", len(invalid))
		}
	}
}

func TestBuildIOSBonjourTXTRecord(t *testing.T) {
	got, err := BuildIOSBonjourTXTRecord("  " + strings.Repeat("AB", 32) + "\n")
	if err != nil {
		t.Fatal(err)
	}
	// Exactly two entries, with no pairing token or other credentials.
	want := "\x43fp=" + strings.Repeat("ab", 32) + "\x03v=1"
	if string(got) != want {
		t.Errorf("Bonjour TXT = %q, want %q", got, want)
	}
	if _, err := BuildIOSBonjourTXTRecord(" \t"); err == nil {
		t.Fatal("accepted blank fingerprint")
	}
}

func TestStartBonjourAdvertise(t *testing.T) {
	if err := (*BonjourAdvertiser)(nil).Close(); err != nil {
		t.Fatal(err)
	}
	txt, err := BuildIOSBonjourTXTRecord(strings.Repeat("ab", 32))
	if err != nil {
		t.Fatal(err)
	}
	adv, err := StartBonjourAdvertise("CineInsight Test", IOSBonjourServiceType, 18446, txt)
	if err != nil {
		t.Fatal(err)
	}
	if (adv != nil) != cgoEnabledForTest {
		t.Errorf("advertiser present = %v, want %v", adv != nil, cgoEnabledForTest)
	}
	var wg sync.WaitGroup
	for range 2 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if err := adv.Close(); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if err := adv.Close(); err != nil {
		t.Fatal(err)
	}
	if cgoEnabledForTest {
		for _, port := range []int{0, 65536} {
			if a, err := StartBonjourAdvertise("", IOSBonjourServiceType, port, txt); err == nil {
				_ = a.Close()
				t.Errorf("accepted invalid port %d", port)
			}
		}
	}
}
