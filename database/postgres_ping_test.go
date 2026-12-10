package database

import (
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"syscall"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
)

func TestPingPostgresOnOpen(t *testing.T) {
	dialError := func(network string) error {
		return &net.OpError{Op: "dial", Net: network, Err: os.NewSyscallError("connect", syscall.EHOSTUNREACH)}
	}
	noRoute := fmt.Errorf("failed to connect: %w", errors.Join(dialError("tcp4"), dialError("tcp6")))
	authFailed := &pgconn.PgError{Code: "28P01", Message: "password authentication failed"}
	for _, test := range []struct {
		name    string
		results []error
	}{
		{"first ping succeeds", []error{nil}},
		{"routes recover", []error{noRoute, nil}},
		{"routes remain unreachable", []error{noRoute, noRoute, noRoute, noRoute}},
		{"authentication fails", []error{authFailed}},
		{"route recovers but authentication fails", []error{noRoute, authFailed}},
		{"mixed address failures", []error{errors.Join(dialError("tcp4"), authFailed)}},
		{"connection refused", []error{syscall.ECONNREFUSED}},
		{"untyped error is not retried", []error{errors.New("no route to host")}},
	} {
		t.Run(test.name, func(t *testing.T) {
			t.Parallel()
			attempts := 0
			var retryDeadline time.Time
			err := pingPostgresOnOpen(func(ctx context.Context) error {
				t.Helper()
				deadline, bounded := ctx.Deadline()
				if attempts == 0 && bounded {
					t.Fatal("initial ping unexpectedly uses the retry deadline")
				}
				if attempts > 0 {
					if !bounded || time.Until(deadline) > 2*time.Second || (!retryDeadline.IsZero() && !deadline.Equal(retryDeadline)) {
						t.Fatalf("retries must share one short deadline, got %v", deadline)
					}
					retryDeadline = deadline
				}
				if attempts >= len(test.results) {
					t.Fatal("unexpected extra ping")
				}
				attempts++
				return test.results[attempts-1]
			})
			if attempts != len(test.results) || err != test.results[len(test.results)-1] {
				t.Fatalf("got %d pings and error %v", attempts, err)
			}
		})
	}
}
