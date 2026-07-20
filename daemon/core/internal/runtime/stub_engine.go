package runtime

import (
	"log/slog"
	"sync"
)

// StubEngine accepts config JSON and logs packet I/O. When an output callback
// is set, inbound packets are echoed back (useful for NE smoke tests).
//
// TODO(sing-box): replace with an Engine that owns github.com/sagernet/sing-box
// Box instance and feeds NEPacketTunnelFlow via a userspace stack / tun adapter.
type StubEngine struct {
	mu     sync.Mutex
	output OutputPacketFn
	cfg    string
}

func NewStubEngine() *StubEngine {
	return &StubEngine{}
}

func (e *StubEngine) Start(configJSON string) error {
	if err := ValidateConfigJSON(configJSON); err != nil {
		return err
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.cfg = configJSON
	slog.Info("stub engine start", "config_preview", preview(configJSON, 120))
	return nil
}

func (e *StubEngine) Stop() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.cfg = ""
	slog.Info("stub engine stop")
}

func (e *StubEngine) InputPacket(data []byte, protocolFamily int) error {
	e.mu.Lock()
	out := e.output
	e.mu.Unlock()
	if len(data) == 0 {
		return nil
	}
	slog.Debug("stub packet in", "len", len(data), "family", protocolFamily)
	// Echo path for NE smoke: write the same packet back through the callback.
	// Real sing-box will consume/produce differently — keep this behind stub only.
	if out != nil {
		cp := make([]byte, len(data))
		copy(cp, data)
		out(cp, protocolFamily)
	}
	return nil
}

func (e *StubEngine) SetOutput(fn OutputPacketFn) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.output = fn
}

func (e *StubEngine) Version() string {
	return "scepter-core 0.1.0-stub (sing-box not linked)"
}

func preview(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n] + "…"
}
