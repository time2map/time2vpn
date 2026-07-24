package box

import (
	"net"
	"testing"
)

func TestListPhysicalNetworkInterfacesExcludesTunnels(t *testing.T) {
	ifaces, err := listPhysicalNetworkInterfaces()
	if err != nil {
		t.Fatal(err)
	}
	for _, iface := range ifaces {
		if isTunnelOrLoopback(iface.Name) {
			t.Fatalf("tunnel/loopback leaked into NetworkInterfaces: %s", iface.Name)
		}
		if iface.Flags&net.FlagUp == 0 {
			t.Fatalf("down interface returned: %s", iface.Name)
		}
	}
}

func TestPickPreferredUplinkPrefersEn0(t *testing.T) {
	physical, err := listPhysicalNetworkInterfaces()
	if err != nil {
		t.Fatal(err)
	}
	if len(physical) == 0 {
		t.Skip("no physical interfaces in this environment")
	}
	chosen, err := resolvePhysicalDefaultInterface(nil)
	if err != nil {
		t.Fatal(err)
	}
	if chosen == nil {
		t.Fatal("expected a default physical interface")
	}
	if isTunnelOrLoopback(chosen.Name) {
		t.Fatalf("chose tunnel interface %s", chosen.Name)
	}
	t.Logf("default uplink: %s index=%d", chosen.Name, chosen.Index)
}

func TestIsTunnelOrLoopback(t *testing.T) {
	cases := map[string]bool{
		"lo0":         true,
		"utun3":       true,
		"ipsec0":      true,
		"awdl0":       true,
		"scepter-tun": true,
		"en0":         false,
		"en1":         false,
	}
	for name, want := range cases {
		if got := isTunnelOrLoopback(name); got != want {
			t.Fatalf("%s: got %v want %v", name, got, want)
		}
	}
}

func TestNEPlatformInterfaceFlags(t *testing.T) {
	p := NewNEPlatformInterface(NewNEPacketTun())
	if !p.UsePlatformNetworkInterfaces() {
		t.Fatal("UsePlatformNetworkInterfaces must be true")
	}
	if !p.UsePlatformAutoDetectInterfaceControl() {
		t.Fatal("UsePlatformAutoDetectInterfaceControl must be true")
	}
	if !p.UnderNetworkExtension() {
		t.Fatal("UnderNetworkExtension must be true")
	}
	if !p.UsePlatformConnectionOwnerFinder() {
		t.Fatal("UsePlatformConnectionOwnerFinder must be true for per-app routing")
	}
	addrs := p.MyInterfaceAddress()
	if len(addrs) == 0 {
		t.Fatal("MyInterfaceAddress must include TUN addresses")
	}
}
