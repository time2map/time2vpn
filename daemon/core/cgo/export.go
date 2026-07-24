// Package main builds libscepter_core.a via:
//
//	go build -buildmode=c-archive -tags with_quic,with_gvisor,with_utls -o build/libscepter_core.a ./cgo
//
// Swift PacketTunnelProvider links the archive and calls the exported ABI.
package main

/*
#include <stdlib.h>
#include <stdint.h>

typedef void (*scepter_output_packet_fn)(const void *data, int len, int protocol_family, void *userdata);

static void scepter_invoke_output(scepter_output_packet_fn fn, void *userdata,
                                  const void *data, int len, int protocol_family) {
	if (fn != NULL) {
		fn(data, len, protocol_family, userdata);
	}
}
*/
import "C"

import (
	"runtime"
	"sync"
	"unsafe"

	coreruntime "github.com/scepter-app/scepter/daemon/core/internal/runtime"
)

var (
	cbMu       sync.Mutex
	outputFn   C.scepter_output_packet_fn
	outputUser unsafe.Pointer

	versionOnce sync.Once
	versionC    *C.char
)

func writeErr(errBuf *C.char, errBufLen C.int, msg string) {
	if errBuf == nil || errBufLen <= 0 {
		return
	}
	dst := unsafe.Slice((*byte)(unsafe.Pointer(errBuf)), int(errBufLen))
	n := copy(dst, msg)
	if n >= int(errBufLen) {
		n = int(errBufLen) - 1
	}
	dst[n] = 0
}

//export scepter_core_start
func scepter_core_start(configJSON *C.char, errBuf *C.char, errBufLen C.int) C.int {
	if configJSON == nil {
		writeErr(errBuf, errBufLen, "config_json is NULL")
		return -1
	}
	cfg := C.GoString(configJSON)
	if err := coreruntime.Default.Start(cfg); err != nil {
		writeErr(errBuf, errBufLen, err.Error())
		return -2
	}
	return 0
}

//export scepter_core_stop
func scepter_core_stop() {
	coreruntime.Default.Stop()
}

//export scepter_core_input_packet
func scepter_core_input_packet(data unsafe.Pointer, length C.int, protocolFamily C.int) C.int {
	if data == nil || length <= 0 {
		return 0
	}
	buf := C.GoBytes(data, length)
	if err := coreruntime.Default.InputPacket(buf, int(protocolFamily)); err != nil {
		return -1
	}
	return 0
}

//export scepter_core_set_output_callback
func scepter_core_set_output_callback(fn C.scepter_output_packet_fn, userdata unsafe.Pointer) {
	cbMu.Lock()
	outputFn = fn
	outputUser = userdata
	cbMu.Unlock()

	if fn == nil {
		coreruntime.Default.SetOutput(nil)
		return
	}
	coreruntime.Default.SetOutput(func(pkt []byte, family int) {
		cbMu.Lock()
		f := outputFn
		u := outputUser
		cbMu.Unlock()
		if f == nil || len(pkt) == 0 {
			return
		}
		// Keep pkt alive across the C call (Go GC must not move/free it).
		var pinner runtime.Pinner
		pinner.Pin(&pkt[0])
		C.scepter_invoke_output(f, u, unsafe.Pointer(&pkt[0]), C.int(len(pkt)), C.int(family))
		pinner.Unpin()
	})
}

//export scepter_core_version
func scepter_core_version() *C.char {
	versionOnce.Do(func() {
		versionC = C.CString(coreruntime.Default.Version())
	})
	return versionC
}

//export scepter_core_is_running
func scepter_core_is_running() C.int {
	if coreruntime.Default.Running() {
		return 1
	}
	return 0
}

//export scepter_core_stats
func scepter_core_stats(packetsIn, packetsOut *C.uint64_t) {
	in, out := coreruntime.Default.Stats()
	if packetsIn != nil {
		*packetsIn = C.uint64_t(in)
	}
	if packetsOut != nil {
		*packetsOut = C.uint64_t(out)
	}
}

//export scepter_core_dns_stats
func scepter_core_dns_stats(dnsIn, dnsOut *C.uint64_t) {
	in, out := coreruntime.Default.DNSStats()
	if dnsIn != nil {
		*dnsIn = C.uint64_t(in)
	}
	if dnsOut != nil {
		*dnsOut = C.uint64_t(out)
	}
}

//export scepter_core_set_log_path
func scepter_core_set_log_path(path *C.char) C.int {
	if path == nil {
		_ = coreruntime.SetLogPath("")
		return 0
	}
	if err := coreruntime.SetLogPath(C.GoString(path)); err != nil {
		return -1
	}
	return 0
}

func main() {}
