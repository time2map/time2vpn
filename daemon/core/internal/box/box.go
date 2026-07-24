package box

import C "github.com/sagernet/sing-box/constant"

// Package box will own the sing-box Box lifecycle.
//
// Wire-in plan (next session or when deps are pinned):
//  1. Add require github.com/sagernet/sing-box to go.mod
//  2. Implement Engine wrapping box.Box + option.Options
//  3. Provide a userspace packet I/O adapter compatible with NEPacketTunnelFlow
//     (sing-tun / gVisor stack path — no classic /dev/tun FD handoff on macOS NE)
//  4. Swap runtime.NewStubEngine() for the real engine in cgo/export.go
//
// Until then Version() reports the stub.

// Version returns the embedded engine identity string.
func Version() string {
	return "scepter-core 0.1.0 (sing-box " + C.Version + ")"
}

// TODO(sing-box): type BoxEngine struct { ... }; func NewBoxEngine() runtime.Engine
