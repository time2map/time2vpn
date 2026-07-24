package runtime

import (
	"strings"
	"testing"
)

func TestBoxEngineStartStopEmptyConfig(t *testing.T) {
	c := New(NewStubEngine())
	cfg := `{"log":{"level":"info"},"inbounds":[],"outbounds":[{"type":"direct","tag":"direct"}]}`
	if err := c.Start(cfg); err != nil {
		t.Fatal(err)
	}
	if !c.Running() {
		t.Fatal("expected running")
	}
	c.Stop()
	if c.Running() {
		t.Fatal("expected stopped")
	}
}

func TestBoxEngineVersion(t *testing.T) {
	c := New(NewStubEngine())
	if c.Version() == "" {
		t.Fatal("expected non-empty version")
	}
	if !strings.Contains(c.Version(), "sing-box") {
		t.Fatal("expected sing-box in version")
	}
}

func TestValidateConfigJSON(t *testing.T) {
	if err := ValidateConfigJSON(""); err == nil {
		t.Fatal("expected error")
	}
	if err := ValidateConfigJSON("{"); err == nil {
		t.Fatal("expected error")
	}
	if err := ValidateConfigJSON(`{}`); err != nil {
		t.Fatal(err)
	}
}

type preStartDropEngine struct {
	started bool

	setOutputCalls int
	lastOutputFn   OutputPacketFn
}

func (e *preStartDropEngine) Start(configJSON string) error {
	_ = configJSON
	e.started = true
	return nil
}

func (e *preStartDropEngine) Stop() {}

func (e *preStartDropEngine) InputPacket(data []byte, protocolFamily int) error {
	_ = data
	_ = protocolFamily
	return nil
}

func (e *preStartDropEngine) SetOutput(fn OutputPacketFn) {
	// Simulate engines that only wire the output sink after Start().
	if !e.started {
		return
	}
	e.setOutputCalls++
	e.lastOutputFn = fn
}

func (e *preStartDropEngine) Version() string { return "test" }

func TestCoreReappliesOutputAfterStart(t *testing.T) {
	engine := &preStartDropEngine{}
	c := New(engine)

	c.SetOutput(func(_ []byte, _ int) {})
	if engine.setOutputCalls != 0 {
		t.Fatal("expected SetOutput not to apply before Start")
	}

	if err := c.Start(`{}`); err != nil {
		t.Fatal(err)
	}
	if engine.setOutputCalls == 0 {
		t.Fatal("expected Core to re-apply SetOutput after Start")
	}
	if engine.lastOutputFn == nil {
		t.Fatal("expected non-nil output function to be applied after Start")
	}
}
