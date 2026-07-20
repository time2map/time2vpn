package runtime

import "testing"

func TestStubStartStop(t *testing.T) {
	c := New(NewStubEngine())
	if err := c.Start(`{"log":{"level":"info"}}`); err != nil {
		t.Fatal(err)
	}
	if !c.Running() {
		t.Fatal("expected running")
	}
	var got int
	c.SetOutput(func(data []byte, _ int) {
		got = len(data)
	})
	pkt := []byte{0x45, 0x00, 0x00, 0x14}
	if err := c.InputPacket(pkt, 4); err != nil {
		t.Fatal(err)
	}
	if got != len(pkt) {
		t.Fatalf("echo len=%d want %d", got, len(pkt))
	}
	c.Stop()
	if c.Running() {
		t.Fatal("expected stopped")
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
