package services

import (
	"io"
	"os"
	"sync/atomic"
	"video-master/internal/lan"
	"video-master/models"
)

// IOSIdentity and IOSPairingInfo alias internal/lan types to preserve existing
// Wails bindings and package signatures.
type (
	IOSIdentity    = lan.IOSIdentity
	IOSPairingInfo = lan.IOSPairingInfo
)

// MediaStateEvent aliases MediaStateChange for additive SSE subscribers.
type MediaStateEvent = MediaStateChange

var iosMediaSubscriberSeq atomic.Uint64

// LANIPv4Hosts returns non-loopback private/link-local IPv4 addresses on
// physical interfaces, with the default-route outbound address first.
func LANIPv4Hosts() []string {
	return lan.LANIPv4Hosts()
}

// IsLANRemoteAddr checks whether addr is a loopback, private LAN, or link-local address.
func IsLANRemoteAddr(addr string) bool {
	return lan.RemoteAllowed(addr)
}

// IOSVideoSourceVersion delegates to videoSourceVersion.
func IOSVideoSourceVersion(id uint, size int64, modNano int64) string {
	return videoSourceVersion(id, size, modNano)
}

// NewIOSBufferedReadSeeker wraps a video file with a 256 KiB read-ahead buffer.
func NewIOSBufferedReadSeeker(file *os.File) io.ReadSeeker {
	return newBufferedReadSeeker(file)
}

// IOSVideoResumable delegates to the canonical resumable predicate.
func IOSVideoResumable(v *models.Video) bool {
	return resumable(v)
}

// AddMediaStateSubscriber registers an additive SSE subscriber on the shared
// media-state bus without affecting SetMediaStateListener.
func AddMediaStateSubscriber() (id uint64, ch <-chan MediaStateEvent, cancel func()) {
	stream, unsub, ok := SubscribeMediaStateEvents(32)
	if !ok {
		return 0, nil, func() {}
	}
	return iosMediaSubscriberSeq.Add(1), stream, unsub
}
