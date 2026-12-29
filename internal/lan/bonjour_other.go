//go:build !darwin || !cgo

package lan

type BonjourAdvertiser struct{}

func StartBonjourAdvertise(serviceName, serviceType string, port int, txtRecord []byte) (*BonjourAdvertiser, error) {
	return nil, nil
}

func (*BonjourAdvertiser) Close() error {
	return nil
}
