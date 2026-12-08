package services

import (
	"reflect"
	"testing"
)

func TestMediaStateBusCore(t *testing.T) {
	bus := NewMediaStateBus(2)

	var listenerEvents []MediaStateChange
	bus.SetListener(func(ev MediaStateChange) {
		listenerEvents = append(listenerEvents, ev)
	})

	ch1, unsub1, ok := bus.Subscribe(4)
	if !ok {
		t.Fatal("expected first subscribe to succeed")
	}
	ch2, unsub2, ok := bus.Subscribe(2)
	if !ok {
		t.Fatal("expected second subscribe to succeed")
	}
	if _, _, ok := bus.Subscribe(4); ok {
		t.Fatal("expected third subscribe to hit maxSubscribers=2")
	}

	ids := []uint{10}
	removed := []uint{20}
	ev1 := bus.Publish(MediaStateChange{
		Kind:       MediaStateKindVideo,
		Action:     MediaStateActionLike,
		Source:     MediaStateSourceMobileFeed,
		IDs:        ids,
		RemovedIDs: removed,
	})
	ids[0] = 999
	removed[0] = 888

	if ev1.Seq != 1 {
		t.Fatalf("expected seq=1, got %d", ev1.Seq)
	}
	if ev1.At.IsZero() {
		t.Fatal("expected non-zero timestamp")
	}

	got1 := <-ch1
	if !reflect.DeepEqual(got1.IDs, []uint{10}) || !reflect.DeepEqual(got1.RemovedIDs, []uint{20}) {
		t.Fatalf("expected cloned slices, got ids=%v removed=%v", got1.IDs, got1.RemovedIDs)
	}
	if len(listenerEvents) != 1 || listenerEvents[0].Seq != 1 {
		t.Fatalf("expected listener event seq=1, got %+v", listenerEvents)
	}

	// Slow subscriber ch2 has buffer=2; publish 3 more events without draining ch2.
	for i := 0; i < 3; i++ {
		ev := bus.Publish(MediaStateChange{
			Kind:   MediaStateKindVideo,
			Action: MediaStateActionView,
			Source: MediaStateSourceDesktop,
			IDs:    []uint{uint(i + 1)},
		})
		if ev.Seq != uint64(i+2) {
			t.Fatalf("expected monotonic seq=%d, got %d", i+2, ev.Seq)
		}
	}

	// ch2 must have dropped oldest (seq 1, 2) and retained newest (seq 3, 4).
	s1 := <-ch2
	s2 := <-ch2
	if s1.Seq != 3 || s2.Seq != 4 {
		t.Fatalf("expected slow subscriber to drop oldest and keep seq 3,4; got %d,%d", s1.Seq, s2.Seq)
	}

	// Idempotent unsubscribe closes channel and frees capacity.
	unsub2()
	unsub2()
	if _, open := <-ch2; open {
		t.Fatal("expected ch2 to be closed after unsubscribe")
	}

	ch3, unsub3, ok := bus.Subscribe(0)
	if !ok {
		t.Fatal("expected subscribe to succeed after unsub2")
	}
	defer unsub3()
	unsub1()
	for range ch1 {
	}
	if _, open := <-ch1; open {
		t.Fatal("expected ch1 to be closed after unsubscribe")
	}
	_ = ch3
}
