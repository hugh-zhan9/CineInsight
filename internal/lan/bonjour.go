package lan

import (
	"errors"
	"fmt"
	"strings"
)

const IOSBonjourServiceType = "_cineinsight._tcp"

// EncodeDNSTXTRecord encodes length-prefixed strings as RFC 1035 TXT data.
func EncodeDNSTXTRecord(entries []string) ([]byte, error) {
	if len(entries) == 0 {
		return []byte{0}, nil
	}
	var record []byte
	for _, entry := range entries {
		if len(entry) == 0 || len(entry) > 255 {
			return nil, fmt.Errorf("invalid DNS TXT entry length: %d bytes", len(entry))
		}
		record = append(record, byte(len(entry)))
		record = append(record, entry...)
	}
	return record, nil
}

// BuildIOSBonjourTXTRecord advertises only the public certificate fingerprint and version.
func BuildIOSBonjourTXTRecord(fingerprint string) ([]byte, error) {
	fp := strings.ToLower(strings.TrimSpace(fingerprint))
	if fp == "" {
		return nil, errors.New("empty iOS certificate fingerprint")
	}
	return EncodeDNSTXTRecord([]string{"fp=" + fp, "v=1"})
}
