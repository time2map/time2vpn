// Package runtime owns the in-process Scepter core state used by the C ABI.
// Phase 1: compileable stub that accepts sing-box JSON and pumps packets via
// callbacks. Replace StubEngine with a real sing-box embed (see box package).
package runtime

import (
	"encoding/json"
	"fmt"
	"log/slog"
	"sync"
	"sync/atomic"
)

// OutputPacketFn mirrors the C ABI output callback (protocol family: 4 or 6).
type OutputPacketFn func(data []byte, protocolFamily int)

// Engine is the pluggable packet/stack backend (stub today, sing-box later).
type Engine interface {
	Start(configJSON string) error
	Stop()
	InputPacket(data []byte, protocolFamily int) error
	SetOutput(fn OutputPacketFn)
	Version() string
}

// Core is the singleton process-wide core instance for the NE appex.
type Core struct {
	mu         sync.Mutex
	engine     Engine
	running    atomic.Bool
	packetsIn  atomic.Uint64
	packetsOut atomic.Uint64
	dnsIn      atomic.Uint64
	dnsOut     atomic.Uint64
	outputFn   OutputPacketFn // stored so we can re-apply after Engine.Start
}

var Default = New(NewStubEngine())

func New(engine Engine) *Core {
	return &Core{engine: engine}
}

func (c *Core) Start(configJSON string) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.running.Load() {
		return fmt.Errorf("core already running")
	}
	if err := c.engine.Start(configJSON); err != nil {
		return err
	}
	c.packetsIn.Store(0)
	c.packetsOut.Store(0)
	c.dnsIn.Store(0)
	c.dnsOut.Store(0)
	// Output callback may be set before Start() (PacketTunnelProvider does that).
	// Some engines initialize their packet sinks only after Start(), so we re-apply
	// the stored callback here to ensure sing-box -> tun writes are not dropped.
	c.engine.SetOutput(c.outputFn)
	c.running.Store(true)
	slog.Info("scepter core started", "config_bytes", len(configJSON), "engine", c.engine.Version())
	return nil
}

func (c *Core) Stop() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.running.Load() {
		return
	}
	c.engine.Stop()
	c.running.Store(false)
	slog.Info("scepter core stopped",
		"packets_in", c.packetsIn.Load(),
		"packets_out", c.packetsOut.Load())
}

func (c *Core) InputPacket(data []byte, protocolFamily int) error {
	if !c.running.Load() {
		return fmt.Errorf("core not running")
	}
	c.packetsIn.Add(1)
	if isDNSPacket(data, protocolFamily) {
		c.dnsIn.Add(1)
	}
	return c.engine.InputPacket(data, protocolFamily)
}

func (c *Core) SetOutput(fn OutputPacketFn) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var wrapped OutputPacketFn
	if fn != nil {
		wrapped = func(data []byte, protocolFamily int) {
			c.packetsOut.Add(1)
			if isDNSPacket(data, protocolFamily) {
				c.dnsOut.Add(1)
			}
			fn(data, protocolFamily)
		}
	}
	c.outputFn = wrapped
	c.engine.SetOutput(wrapped)
}

func (c *Core) Version() string {
	return c.engine.Version()
}

func (c *Core) Running() bool {
	return c.running.Load()
}

// Stats returns packets processed since the last successful Start.
func (c *Core) Stats() (packetsIn, packetsOut uint64) {
	return c.packetsIn.Load(), c.packetsOut.Load()
}

// DNSStats returns UDP/TCP port-53 packet counts since the last successful Start.
func (c *Core) DNSStats() (dnsIn, dnsOut uint64) {
	return c.dnsIn.Load(), c.dnsOut.Load()
}

// isDNSPacket heuristically detects DNS by IPv4/IPv6 + UDP/TCP destination or source port 53.
func isDNSPacket(data []byte, protocolFamily int) bool {
	switch protocolFamily {
	case 6:
		if len(data) < 40+4 {
			return false
		}
		next := data[6]
		// Skip simple extension headers? Keep minimal: only next-header UDP(17)/TCP(6).
		if next != 17 && next != 6 {
			return false
		}
		off := 40
		srcPort := int(data[off])<<8 | int(data[off+1])
		dstPort := int(data[off+2])<<8 | int(data[off+3])
		return srcPort == 53 || dstPort == 53
	default:
		if len(data) < 20+4 {
			return false
		}
		ihl := int(data[0]&0x0f) * 4
		if ihl < 20 || len(data) < ihl+4 {
			return false
		}
		proto := data[9]
		if proto != 17 && proto != 6 {
			return false
		}
		srcPort := int(data[ihl])<<8 | int(data[ihl+1])
		dstPort := int(data[ihl+2])<<8 | int(data[ihl+3])
		return srcPort == 53 || dstPort == 53
	}
}

// ValidateConfigJSON checks the config is non-empty JSON object (stub gate).
// TODO(sing-box): replace with box.Check / sing-box options decode.
func ValidateConfigJSON(configJSON string) error {
	if configJSON == "" {
		return fmt.Errorf("empty config")
	}
	var probe any
	if err := json.Unmarshal([]byte(configJSON), &probe); err != nil {
		return fmt.Errorf("invalid json: %w", err)
	}
	return nil
}
