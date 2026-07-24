package box

import (
	"strings"
	"testing"
)

func TestVersion(t *testing.T) {
	if Version() == "" {
		t.Fatal("expected non-empty version stub")
	}
	if !strings.Contains(Version(), "sing-box") {
		t.Fatal("expected sing-box in version")
	}
}
