//go:build !darwin && !linux

package bt

type BTFileCredentialLock struct{ Path string }

func (BTFileCredentialLock) TryLock() (func(), error) { return nil, ErrBTCredentials }
