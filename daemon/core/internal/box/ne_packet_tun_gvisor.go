//go:build with_gvisor

package box

import (
	"context"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	tun "github.com/sagernet/sing-tun"
)

// Ensure NEPacketTun satisfies sing-tun's GVisorTun when built with with_gvisor.
var _ tun.GVisorTun = (*NEPacketTun)(nil)

func (t *NEPacketTun) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	mtu := t.mtu
	if mtu == 0 {
		mtu = defaultMTU
	}
	ep := channel.New(1024, mtu, "")
	t.endpointMu.Lock()
	t.gvisorEndpoint = ep
	t.endpointMu.Unlock()
	return ep, stack.NICOptions{}, nil
}

func (t *NEPacketTun) WritePacket(pkt *stack.PacketBuffer) (int, error) {
	family := 4
	if pkt.NetworkProtocolNumber == header.IPv6ProtocolNumber {
		family = 6
	}
	var data []byte
	for _, slice := range pkt.AsSlices() {
		data = append(data, slice...)
	}
	if len(data) == 0 {
		return 0, nil
	}
	t.emitIP(data, family)
	return len(data), nil
}

func (t *NEPacketTun) startGVisorPumps() {
	t.startOnce.Do(func() {
		t.endpointMu.Lock()
		ep, _ := t.gvisorEndpoint.(*channel.Endpoint)
		t.endpointMu.Unlock()
		if ep == nil {
			// system/mixed stack: Read/Write path only.
			return
		}
		ctx, cancel := context.WithCancel(context.Background())
		t.endpointMu.Lock()
		t.cancel = cancel
		t.endpointMu.Unlock()

		go t.gvisorInboundLoop(ep)
		go t.gvisorOutboundLoop(ctx, ep)
	})
}

func (t *NEPacketTun) closeGVisorEndpoint() {
	t.endpointMu.Lock()
	ep, _ := t.gvisorEndpoint.(*channel.Endpoint)
	t.gvisorEndpoint = nil
	t.endpointMu.Unlock()
	if ep != nil {
		ep.Close()
	}
}

func (t *NEPacketTun) gvisorInboundLoop(ep *channel.Endpoint) {
	for {
		select {
		case <-t.closedCh:
			return
		case pkt := <-t.inboundCh:
			if pkt.ip == nil {
				return
			}
			protocol := tcpip.NetworkProtocolNumber(header.IPv4ProtocolNumber)
			if pkt.family == 6 || (len(pkt.ip) > 0 && pkt.ip[0]>>4 == 6) {
				protocol = header.IPv6ProtocolNumber
			}
			pb := stack.NewPacketBuffer(stack.PacketBufferOptions{
				Payload:           buffer.MakeWithData(pkt.ip),
				IsForwardedPacket: true,
			})
			ep.InjectInbound(protocol, pb)
			pb.DecRef()
		}
	}
}

func (t *NEPacketTun) gvisorOutboundLoop(ctx context.Context, ep *channel.Endpoint) {
	for {
		pkt := ep.ReadContext(ctx)
		if pkt == nil {
			return
		}
		_, _ = t.WritePacket(pkt)
		pkt.DecRef()
	}
}
