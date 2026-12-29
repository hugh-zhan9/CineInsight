//go:build darwin && cgo

package lan

/*
#include <arpa/inet.h>
#include <dns_sd.h>
#include <stdlib.h>

// htons is a macro on macOS.
static DNSServiceErrorType registerBonjour(DNSServiceRef *ref, const char *name,
    const char *regType, uint16_t port, uint16_t txtLen, const void *txt) {
    return DNSServiceRegister(ref, 0, 0, name, regType, "local.", NULL,
        htons(port), txtLen, txt, NULL, NULL);
}
*/
import "C"

import (
	"fmt"
	"math"
	"sync"
	"unsafe"
)

type BonjourAdvertiser struct {
	mu    sync.Mutex
	sdRef C.DNSServiceRef
}

func StartBonjourAdvertise(serviceName, serviceType string, port int, txtRecord []byte) (*BonjourAdvertiser, error) {
	if port < 1 || port > math.MaxUint16 {
		return nil, fmt.Errorf("invalid Bonjour port: %d", port)
	}
	if len(txtRecord) > math.MaxUint16 {
		return nil, fmt.Errorf("Bonjour TXT record too large: %d bytes", len(txtRecord))
	}
	var name *C.char
	if serviceName != "" {
		name = C.CString(serviceName)
		defer C.free(unsafe.Pointer(name))
	}
	regType := C.CString(serviceType)
	defer C.free(unsafe.Pointer(regType))
	var txt unsafe.Pointer
	if len(txtRecord) > 0 {
		txt = unsafe.Pointer(&txtRecord[0])
	}
	var ref C.DNSServiceRef
	code := C.registerBonjour(&ref, name, regType, C.uint16_t(port), C.uint16_t(len(txtRecord)), txt)
	if code != C.kDNSServiceErr_NoError {
		return nil, fmt.Errorf("DNSServiceRegister: %d", code)
	}
	return &BonjourAdvertiser{sdRef: ref}, nil
}

func (a *BonjourAdvertiser) Close() error {
	if a == nil {
		return nil
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.sdRef != nil {
		C.DNSServiceRefDeallocate(a.sdRef)
		a.sdRef = nil
	}
	return nil
}
