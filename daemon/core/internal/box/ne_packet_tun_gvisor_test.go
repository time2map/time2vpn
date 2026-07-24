//go:build with_gvisor

package box

import (
	"testing"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
)

func TestNEPacketTunGVisorEndpoint(t *testing.T) {
	tun := NewNEPacketTun()
	tun.Configure("test-tun", 1400)

	var got []byte
	var gotFamily int
	tun.SetOutput(func(data []byte, family int) {
		got = append([]byte(nil), data...)
		gotFamily = family
	})

	ep, _, err := tun.NewEndpoint()
	if err != nil {
		t.Fatal(err)
	}
	ch, ok := ep.(*channel.Endpoint)
	if !ok {
		t.Fatalf("expected *channel.Endpoint, got %T", ep)
	}

	if err := tun.Start(); err != nil {
		t.Fatal(err)
	}
	defer tun.Close()

	// Minimal IPv4 UDP datagram (header only + 1 byte) for WritePacket round-trip.
	ip := make([]byte, 28)
	ip[0] = 0x45
	ip[9] = 17 // UDP
	ip[16], ip[17], ip[18], ip[19] = 1, 2, 3, 4
	ip[12], ip[13], ip[14], ip[15] = 10, 0, 0, 1

	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(ip),
	})
	pkt.NetworkProtocolNumber = header.IPv4ProtocolNumber
	n, err := tun.WritePacket(pkt)
	pkt.DecRef()
	if err != nil {
		t.Fatal(err)
	}
	if n != len(ip) {
		t.Fatalf("WritePacket n=%d want %d", n, len(ip))
	}
	if gotFamily != 4 || len(got) != len(ip) {
		t.Fatalf("output family=%d len=%d", gotFamily, len(got))
	}
	_ = ch
}
