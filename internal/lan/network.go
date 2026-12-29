package lan

import (
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"strings"
)

// Interface is a testable snapshot of net.Interface and its parsed addresses.
type Interface struct {
	Name  string
	Flags net.Flags
	Addrs []netip.Addr
}

// 手机连不上的接口：macOS 的互联网共享/虚拟机网桥（bridge、vmnet）、VPN 隧道
// （utun）、AirDrop 与热点（awdl、llw、ap、anpi）、容器网络（docker、veth、
// tap、tun、vboxnet）。这些地址列出来只会让人挨个去试。
var virtualInterfacePrefixes = []string{
	"anpi", "ap", "awdl", "bridge", "docker", "llw", "tap", "tun", "utun", "vboxnet", "veth", "vmnet",
}

var tailnetIPv4Prefix = netip.MustParsePrefix("100.64.0.0/10")

// NormalizeLocalHost accepts a single DNS label with an optional .local suffix.
func NormalizeLocalHost(hostname string) string {
	host := strings.TrimSuffix(strings.TrimSpace(hostname), ".")
	label, domain, qualified := strings.Cut(host, ".")
	if qualified && !strings.EqualFold(domain, "local") {
		return ""
	}
	if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
		return ""
	}
	for _, c := range label {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-') {
			return ""
		}
	}
	return label + ".local"
}

// LocalHostname returns the machine's .local name, or "" if unavailable.
func LocalHostname() string {
	host, err := os.Hostname()
	if err != nil {
		return ""
	}
	return NormalizeLocalHost(host)
}

// RemoteAllowed reports whether remoteAddr is a loopback, private LAN, or link-local IP.
func RemoteAllowed(remoteAddr string) bool {
	host := remoteAddr
	if h, _, err := net.SplitHostPort(remoteAddr); err == nil {
		host = h
	}
	addr, err := netip.ParseAddr(host)
	if err != nil {
		return false
	}
	return addr.IsLoopback() || addr.IsPrivate() || addr.IsLinkLocalUnicast()
}

// IsTailnetIPv4 reports whether addr is in the Tailscale CGNAT IPv4 range.
func IsTailnetIPv4(addr netip.Addr) bool {
	return tailnetIPv4Prefix.Contains(addr.Unmap())
}

// TailnetRemoteAllowed reports whether remoteAddr is in the Tailscale CGNAT IPv4 range.
func TailnetRemoteAllowed(remoteAddr string) bool {
	host := remoteAddr
	if h, _, err := net.SplitHostPort(remoteAddr); err == nil {
		host = h
	}
	addr, err := netip.ParseAddr(host)
	return err == nil && IsTailnetIPv4(addr)
}

// SameOriginMutation verifies that Origin and Referer headers (when present) match r.Host.
func SameOriginMutation(r *http.Request) bool {
	host := r.Host
	if host == "" {
		return false
	}
	for _, header := range []string{"Origin", "Referer"} {
		raw := strings.TrimSpace(r.Header.Get(header))
		if raw == "" {
			continue
		}
		parsed, err := url.Parse(raw)
		if err != nil || !strings.EqualFold(parsed.Host, host) {
			return false
		}
	}
	return true
}

// ClientKey normalizes a TCP remote address into a rate-limiting key.
// Ports are stripped; IPv4-mapped IPv6 addresses are unmapped to IPv4;
// other IPv6 addresses are grouped by /64 prefix.
func ClientKey(remoteAddr string) string {
	host := remoteAddr
	if h, _, err := net.SplitHostPort(remoteAddr); err == nil {
		host = h
	}
	addr, err := netip.ParseAddr(host)
	if err != nil {
		return host
	}
	addr = addr.WithZone("").Unmap()
	if addr.Is4() {
		return addr.String()
	}
	prefix, err := addr.Prefix(64)
	if err != nil {
		return addr.String()
	}
	return prefix.String()
}

// IsVirtualInterfaceName reports whether an interface name matches known virtual/tunnel prefixes.
func IsVirtualInterfaceName(name string) bool {
	lower := strings.ToLower(strings.TrimSpace(name))
	for _, prefix := range virtualInterfacePrefixes {
		if strings.HasPrefix(lower, prefix) {
			return true
		}
	}
	return false
}

// primaryOutboundIPv4Addr 借一次 UDP "连接"问内核默认路由从哪块网卡出去。UDP 不握手，
// 不会真发包，拿不到就返回零值，调用方照常列出其余候选。
func primaryOutboundIPv4Addr() netip.Addr {
	conn, err := net.Dial("udp4", "203.0.113.1:9")
	if err != nil {
		return netip.Addr{}
	}
	defer conn.Close()
	addr, ok := conn.LocalAddr().(*net.UDPAddr)
	if !ok {
		return netip.Addr{}
	}
	ip, ok := netip.AddrFromSlice(addr.IP.To4())
	if !ok {
		return netip.Addr{}
	}
	return ip
}

// PrimaryOutboundIPv4 returns the default-route outbound IPv4 address string, or "" if unavailable.
func PrimaryOutboundIPv4() string {
	ip := primaryOutboundIPv4Addr()
	if !ip.IsValid() {
		return ""
	}
	return ip.String()
}

// CollectLANInterfaces snapshots all local network interfaces and their parsed IP addresses.
func CollectLANInterfaces() []Interface {
	interfaces, err := net.Interfaces()
	if err != nil {
		return nil
	}
	result := make([]Interface, 0, len(interfaces))
	for _, iface := range interfaces {
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		parsed := make([]netip.Addr, 0, len(addrs))
		for _, addr := range addrs {
			prefix, err := netip.ParsePrefix(addr.String())
			if err != nil {
				continue
			}
			parsed = append(parsed, prefix.Addr())
		}
		result = append(result, Interface{Name: iface.Name, Flags: iface.Flags, Addrs: parsed})
	}
	return result
}

// BuildLANIPv4Hosts filters interfaces to reachable non-virtual IPv4 private/link-local
// addresses, placing primary first when present.
func BuildLANIPv4Hosts(interfaces []Interface, primary netip.Addr) []string {
	hosts := make([]string, 0, len(interfaces))
	seen := make(map[string]struct{})
	var primaryHost string

	for _, iface := range interfaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 || iface.Flags&net.FlagPointToPoint != 0 {
			continue
		}
		if IsVirtualInterfaceName(iface.Name) {
			continue
		}
		for _, ip := range iface.Addrs {
			if !ip.Is4() || !(ip.IsPrivate() || ip.IsLinkLocalUnicast()) {
				continue
			}
			host := ip.String()
			if _, exists := seen[host]; exists {
				continue
			}
			seen[host] = struct{}{}
			if primary.IsValid() && ip == primary {
				primaryHost = host
				continue
			}
			hosts = append(hosts, host)
		}
	}
	if primaryHost != "" {
		hosts = append([]string{primaryHost}, hosts...)
	}
	return hosts
}

// LANIPv4Hosts returns non-loopback private/link-local IPv4 addresses on
// physical interfaces, with the default-route outbound address first.
func LANIPv4Hosts() []string {
	return BuildLANIPv4Hosts(CollectLANInterfaces(), primaryOutboundIPv4Addr())
}

// BuildTailnetIPv4Hosts collects unique Tailnet IPv4 addresses in traversal order,
// including addresses on point-to-point interfaces such as macOS utun.
func BuildTailnetIPv4Hosts(interfaces []Interface) []string {
	hosts := make([]string, 0, len(interfaces))
	seen := make(map[string]struct{})
	for _, iface := range interfaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		for _, ip := range iface.Addrs {
			if !IsTailnetIPv4(ip) {
				continue
			}
			host := ip.Unmap().String()
			if _, exists := seen[host]; exists {
				continue
			}
			seen[host] = struct{}{}
			hosts = append(hosts, host)
		}
	}
	return hosts
}

// TailnetIPv4Hosts returns the local Tailnet IPv4 addresses.
func TailnetIPv4Hosts() []string {
	return BuildTailnetIPv4Hosts(CollectLANInterfaces())
}

// BuildLANURLs formats reachable LAN IPv4 hosts as http://<host>:<port><path> URLs,
// placing primary first when present.
func BuildLANURLs(interfaces []Interface, primary netip.Addr, port int, path string) []string {
	if path != "" && !strings.HasPrefix(path, "/") {
		path = "/" + path
	}
	hosts := BuildLANIPv4Hosts(interfaces, primary)
	urls := make([]string, 0, len(hosts))
	for _, host := range hosts {
		urls = append(urls, fmt.Sprintf("http://%s:%d%s", host, port, path))
	}
	return urls
}

// LANURLs returns reachable LAN HTTP URLs for the given port and path,
// with the default-route outbound address first.
func LANURLs(port int, path string) []string {
	return BuildLANURLs(CollectLANInterfaces(), primaryOutboundIPv4Addr(), port, path)
}
