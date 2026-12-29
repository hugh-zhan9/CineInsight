package lan

import (
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"slices"
	"strings"
	"testing"
)

func TestNormalizeLocalHost(t *testing.T) {
	maxLabel := strings.Repeat("a", 63)
	for _, tc := range []struct{ host, want string }{
		{"Mac-1", "Mac-1.local"},
		{"a.", "a.local"},
		{"mac.local", "mac.local"},
		{"  My-Mac.LOCAL.\t", "My-Mac.local"},
		{maxLabel, maxLabel + ".local"},
		{maxLabel + "a.local", ""},
		{"foo.corp.com", ""},
		{"foo.corp.local", ""},
		{"192.168.1.5", ""},
		{"::1", ""},
		{"-mac", ""},
		{"mac-.local", ""},
		{"my mac", ""},
		{"my_mac", ""},
		{"电脑.local", ""},
		{".local", ""},
		{"  ", ""},
		{"", ""},
	} {
		if got := NormalizeLocalHost(tc.host); got != tc.want {
			t.Errorf("NormalizeLocalHost(%q) = %q, want %q", tc.host, got, tc.want)
		}
	}
}

func TestRemoteAllowed(t *testing.T) {
	cases := []struct {
		addr string
		want bool
	}{
		{"127.0.0.1:54321", true},
		{"[::1]:54321", true},
		{"192.168.1.20:8080", true},
		{"10.0.0.5:1234", true},
		{"172.16.4.9:9999", true},
		{"169.254.1.2:443", true},
		{"[fe80::1]:443", true},
		{"[fd00:1:2:3::1]:443", true},
		{"192.168.1.20", true},
		{"100.69.193.19:1234", false},
		{"8.8.8.8:443", false},
		{"203.0.113.10:8080", false},
		{"[2001:db8::1]:8080", false},
		{"", false},
		{"not-an-ip", false},
	}
	for _, tc := range cases {
		if got := RemoteAllowed(tc.addr); got != tc.want {
			t.Errorf("RemoteAllowed(%q) = %v, want %v", tc.addr, got, tc.want)
		}
	}
}

func TestTailnetIPv4(t *testing.T) {
	cases := []struct {
		addr string
		want bool
	}{
		{"100.64.0.0", true},
		{"100.64.0.1", true},
		{"100.69.193.19", true},
		{"100.127.255.254", true},
		{"100.127.255.255", true},
		{"100.63.255.255", false},
		{"100.128.0.1", false},
		{"192.168.1.2", false},
		{"::ffff:100.70.0.1", true},
		{"fd7a:115c:a1e0::1", false},
		{"not-an-ip", false},
	}
	for _, tc := range cases {
		addr, _ := netip.ParseAddr(tc.addr)
		if got := IsTailnetIPv4(addr); got != tc.want {
			t.Errorf("IsTailnetIPv4(%q) = %v, want %v", tc.addr, got, tc.want)
		}
		for _, remoteAddr := range []string{tc.addr, net.JoinHostPort(tc.addr, "1234")} {
			if got := TailnetRemoteAllowed(remoteAddr); got != tc.want {
				t.Errorf("TailnetRemoteAllowed(%q) = %v, want %v", remoteAddr, got, tc.want)
			}
		}
	}
}

func TestSameOriginMutation(t *testing.T) {
	makeReq := func(host, origin, referer string) *http.Request {
		r := httptest.NewRequest(http.MethodPost, "http://example.invalid/api", nil)
		r.Host = host
		if origin != "" {
			r.Header.Set("Origin", origin)
		}
		if referer != "" {
			r.Header.Set("Referer", referer)
		}
		return r
	}

	cases := []struct {
		name    string
		host    string
		origin  string
		referer string
		want    bool
	}{
		{"no headers", "192.168.1.10:18088", "", "", true},
		{"matching origin", "192.168.1.10:18088", "http://192.168.1.10:18088", "", true},
		{"matching origin and referer", "192.168.1.10:18088", "http://192.168.1.10:18088", "http://192.168.1.10:18088/short/", true},
		{"case-insensitive host match", "LocalHost:18088", "http://localhost:18088", "", true},
		{"empty host rejected", "", "http://127.0.0.1:18088", "", false},
		{"mismatched origin host", "192.168.1.10:18088", "http://evil.example:18088", "", false},
		{"mismatched origin port", "192.168.1.10:18088", "http://192.168.1.10:8080", "", false},
		{"mismatched referer", "192.168.1.10:18088", "", "http://192.168.1.11:18088/short/", false},
		{"malformed origin", "192.168.1.10:18088", "://bad-url", "", false},
	}
	for _, tc := range cases {
		if got := SameOriginMutation(makeReq(tc.host, tc.origin, tc.referer)); got != tc.want {
			t.Errorf("%s: SameOriginMutation = %v, want %v", tc.name, got, tc.want)
		}
	}
}

func TestClientKey(t *testing.T) {
	samePairs := [][2]string{
		{"192.168.1.5:1000", "192.168.1.5:2000"},
		{"[::ffff:192.168.1.5]:1000", "192.168.1.5:2000"},
		{"[2001:db8:1:2::1]:1", "[2001:db8:1:2:ffff:ffff:ffff:ffff]:9"},
		{"[fe80::1%en0]:1", "[fe80::2]:2"},
	}
	for _, pair := range samePairs {
		if a, b := ClientKey(pair[0]), ClientKey(pair[1]); a != b {
			t.Errorf("ClientKey(%q)=%q != ClientKey(%q)=%q", pair[0], a, pair[1], b)
		}
	}

	diffPairs := [][2]string{
		{"192.168.1.5:1", "192.168.1.6:1"},
		{"[2001:db8:1:2::1]:1", "[2001:db8:1:3::1]:1"},
	}
	for _, pair := range diffPairs {
		if a, b := ClientKey(pair[0]), ClientKey(pair[1]); a == b {
			t.Errorf("ClientKey(%q) == ClientKey(%q) == %q, expected different", pair[0], pair[1], a)
		}
	}

	if got := ClientKey("invalid-host"); got != "invalid-host" {
		t.Errorf("ClientKey(invalid-host) = %q, want invalid-host", got)
	}
}

func TestBuildLANHostsAndURLs(t *testing.T) {
	ifaces := []Interface{
		{Name: "lo0", Flags: net.FlagUp | net.FlagLoopback, Addrs: []netip.Addr{netip.MustParseAddr("127.0.0.1")}},
		{Name: "en5", Flags: net.FlagUp, Addrs: []netip.Addr{netip.MustParseAddr("192.168.8.20")}},
		{Name: "en0", Flags: net.FlagUp, Addrs: []netip.Addr{netip.MustParseAddr("192.168.162.250"), netip.MustParseAddr("8.8.8.8")}},
		{Name: "bridge100", Flags: net.FlagUp, Addrs: []netip.Addr{netip.MustParseAddr("192.168.139.3")}},
		{Name: "utun4", Flags: net.FlagUp | net.FlagPointToPoint, Addrs: []netip.Addr{netip.MustParseAddr("10.8.0.2")}},
		{Name: "en9", Flags: 0, Addrs: []netip.Addr{netip.MustParseAddr("192.168.50.7")}},
	}

	primary := netip.MustParseAddr("192.168.162.250")
	hosts := BuildLANIPv4Hosts(ifaces, primary)
	wantHosts := []string{"192.168.162.250", "192.168.8.20"}
	if len(hosts) != len(wantHosts) || hosts[0] != wantHosts[0] || hosts[1] != wantHosts[1] {
		t.Fatalf("BuildLANIPv4Hosts = %v, want %v", hosts, wantHosts)
	}

	urls := BuildLANURLs(ifaces, primary, 18088, "/short/")
	wantURLs := []string{
		"http://192.168.162.250:18088/short/",
		"http://192.168.8.20:18088/short/",
	}
	if len(urls) != len(wantURLs) || urls[0] != wantURLs[0] || urls[1] != wantURLs[1] {
		t.Fatalf("BuildLANURLs = %v, want %v", urls, wantURLs)
	}

	if !IsVirtualInterfaceName("bridge100") || !IsVirtualInterfaceName("UTUN0") || IsVirtualInterfaceName("en0") {
		t.Fatalf("unexpected IsVirtualInterfaceName results")
	}
}

func TestBuildTailnetIPv4Hosts(t *testing.T) {
	ifaces := []Interface{
		{Name: "utun4", Flags: net.FlagUp | net.FlagPointToPoint, Addrs: []netip.Addr{netip.MustParseAddr("100.69.193.19")}},
		{Name: "en0", Flags: net.FlagUp, Addrs: []netip.Addr{
			netip.MustParseAddr("192.168.1.2"),
			netip.MustParseAddr("::ffff:100.69.193.19"),
			netip.MustParseAddr("100.64.0.1"),
		}},
		{Name: "en9", Flags: 0, Addrs: []netip.Addr{netip.MustParseAddr("100.70.0.1")}},
		{Name: "lo0", Flags: net.FlagUp | net.FlagLoopback, Addrs: []netip.Addr{netip.MustParseAddr("100.70.0.2")}},
	}
	want := []string{"100.69.193.19", "100.64.0.1"}
	if got := BuildTailnetIPv4Hosts(ifaces); !slices.Equal(got, want) {
		t.Errorf("BuildTailnetIPv4Hosts = %v, want %v", got, want)
	}
	if got := BuildTailnetIPv4Hosts(nil); got == nil || len(got) != 0 {
		t.Errorf("BuildTailnetIPv4Hosts(nil) = %#v, want a non-nil empty slice", got)
	}
}
