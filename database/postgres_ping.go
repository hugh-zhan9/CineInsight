package database

import (
	"context"
	"errors"
	"syscall"
	"time"
)

func pingPostgresOnOpen(ping func(context.Context) error) error {
	err := ping(context.Background())
	if !onlyHostUnreachable(err) {
		return err
	}
	retryCtx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	for _, delay := range [...]time.Duration{100 * time.Millisecond, 300 * time.Millisecond, 900 * time.Millisecond} {
		select {
		case <-retryCtx.Done():
			return err
		case <-time.After(delay):
		}
		err = ping(retryCtx)
		if !onlyHostUnreachable(err) {
			return err
		}
	}
	return err
}

func onlyHostUnreachable(err error) bool {
	switch wrapped := err.(type) {
	case interface{ Unwrap() []error }:
		causes := wrapped.Unwrap()
		for _, cause := range causes {
			if !onlyHostUnreachable(cause) {
				return false
			}
		}
		return len(causes) > 0
	case interface{ Unwrap() error }:
		return onlyHostUnreachable(wrapped.Unwrap())
	default:
		return errors.Is(err, syscall.EHOSTUNREACH)
	}
}
