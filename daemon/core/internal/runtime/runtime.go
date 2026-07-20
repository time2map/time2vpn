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
	mu     sync.Mutex
	engine Engine
	running atomic.Bool
	packetsIn  atomic.Uint64
	packetsOut atomic.Uint64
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
	return c.engine.InputPacket(data, protocolFamily)
}

func (c *Core) SetOutput(fn OutputPacketFn) {
	c.mu.Lock()
	defer c.mu.Unlock()
	wrapped := fn
	if fn != nil {
		wrapped = func(data []byte, protocolFamily int) {
			c.packetsOut.Add(1)
			fn(data, protocolFamily)
		}
	}
	c.engine.SetOutput(wrapped)
}

func (c *Core) Version() string {
	return c.engine.Version()
}

func (c *Core) Running() bool {
	return c.running.Load()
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
