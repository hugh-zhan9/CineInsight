package services

import (
	"sync"
	"time"
)

const (
	MediaStateKindVideo = "video"
	MediaStateKindImage = "image"

	MediaStateActionView     = "view"
	MediaStateActionProgress = "progress"
	MediaStateActionFavorite = "favorite"
	MediaStateActionLike     = "like"
	MediaStateActionWatched  = "watched"
	MediaStateActionRating   = "rating"
	MediaStateActionTag      = "tag"
	MediaStateActionMetadata = "metadata"
	MediaStateActionBookmark = "bookmark"
	MediaStateActionDelete   = "delete"
	MediaStateActionRestore  = "restore"

	MediaStateSourceMobileFeed    = "mobile_feed"
	MediaStateSourceAndroidViewer = "android_viewer"
	MediaStateSourceIOS           = "ios"
	MediaStateSourceJellyfin      = "jellyfin"
	MediaStateSourceDesktop       = "desktop"
)

type MediaStateChange struct {
	Seq        uint64    `json:"seq"`
	Kind       string    `json:"kind"`
	Action     string    `json:"action"`
	Source     string    `json:"source"`
	IDs        []uint    `json:"ids,omitempty"`
	RemovedIDs []uint    `json:"removed_ids,omitempty"`
	At         time.Time `json:"at" ts_type:"string"`
}

type MediaStateBus struct {
	mu             sync.Mutex
	seq            uint64
	maxSubscribers int
	listener       func(MediaStateChange)
	subscribers    map[chan MediaStateChange]struct{}
}

func NewMediaStateBus(maxSubscribers int) *MediaStateBus {
	if maxSubscribers <= 0 {
		maxSubscribers = 64
	}
	return &MediaStateBus{
		maxSubscribers: maxSubscribers,
		subscribers:    make(map[chan MediaStateChange]struct{}),
	}
}

func (b *MediaStateBus) SetListener(fn func(MediaStateChange)) {
	b.mu.Lock()
	b.listener = fn
	b.mu.Unlock()
}

func (b *MediaStateBus) Subscribe(buffer int) (<-chan MediaStateChange, func(), bool) {
	if buffer <= 0 {
		buffer = 32
	}
	b.mu.Lock()
	if len(b.subscribers) >= b.maxSubscribers {
		b.mu.Unlock()
		return nil, nil, false
	}
	ch := make(chan MediaStateChange, buffer)
	b.subscribers[ch] = struct{}{}
	b.mu.Unlock()

	var once sync.Once
	unsubscribe := func() {
		once.Do(func() {
			b.mu.Lock()
			if _, ok := b.subscribers[ch]; ok {
				delete(b.subscribers, ch)
				close(ch)
			}
			b.mu.Unlock()
		})
	}
	return ch, unsubscribe, true
}

func cloneMediaStateIDs(ids []uint) []uint {
	if len(ids) == 0 {
		return nil
	}
	cloned := make([]uint, len(ids))
	copy(cloned, ids)
	return cloned
}

func (b *MediaStateBus) Publish(event MediaStateChange) MediaStateChange {
	event.IDs = cloneMediaStateIDs(event.IDs)
	event.RemovedIDs = cloneMediaStateIDs(event.RemovedIDs)
	if event.At.IsZero() {
		event.At = time.Now()
	}

	b.mu.Lock()
	b.seq++
	event.Seq = b.seq
	listener := b.listener
	for ch := range b.subscribers {
		select {
		case ch <- event:
		default:
			select {
			case <-ch:
			default:
			}
			select {
			case ch <- event:
			default:
			}
		}
	}
	b.mu.Unlock()

	if listener != nil {
		listener(event)
	}
	return event
}

var defaultMediaStateBus = NewMediaStateBus(64)

func SetMediaStateListener(fn func(MediaStateChange)) {
	defaultMediaStateBus.SetListener(fn)
}

func SubscribeMediaStateEvents(buffer int) (<-chan MediaStateChange, func(), bool) {
	return defaultMediaStateBus.Subscribe(buffer)
}

func PublishMediaStateChange(kind, action, source string, ids, removedIDs []uint) {
	defaultMediaStateBus.Publish(MediaStateChange{
		Kind:       kind,
		Action:     action,
		Source:     source,
		IDs:        ids,
		RemovedIDs: removedIDs,
	})
}
