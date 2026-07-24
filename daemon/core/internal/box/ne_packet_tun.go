package box

import (
	"context"
	"errors"
	"io"
	"os"
	"sync"

	"golang.org/x/sys/unix"

	"github.com/sagernet/sing-tun"
)

const (
	packetOffset = 4 // sing-tun's Darwin utun "address family" prefix (PacketOffset)
	defaultMTU   = 1400
)

// OutputPacketFn is the packet sink used by sing-box (via sing-tun stack).
// It expects payload to be a raw IP packet (no utun prefix).
type OutputPacketFn func(data []byte, protocolFamily int)

type nePacket struct {
	family int
	ip     []byte
}

// NEPacketTun is a userspace tun.Tun implementation backed by NEPacketTunnelFlow's
// packet pump. sing-tun on Darwin expects a 4-byte utun prefix before each IP packet
// for the system/mixed stacks; we synthesize that prefix on Read and strip it on Write.
//
// With stack=gvisor (preferred for NE), NewEndpoint/WritePacket use a gVisor
// channel.Endpoint and never rely on kernel TCP write-back — system stack cannot
// complete TCP on a fake NE tun because NAT'd SYNs written via Tun.Write go to
// NEPacketTunnelFlow instead of a local listener on 10.255.0.1.
type NEPacketTun struct {
	name string
	mtu  uint32

	outputMu sync.RWMutex
	output   OutputPacketFn

	closeOnce sync.Once
	closedCh  chan struct{}
	inboundCh chan nePacket

	// gVisor channel endpoint + pumps (see ne_packet_tun_gvisor.go).
	endpointMu     sync.Mutex
	cancel         context.CancelFunc
	startOnce      sync.Once
	gvisorEndpoint any // *channel.Endpoint when built with with_gvisor
}

func NewNEPacketTun() *NEPacketTun {
	return &NEPacketTun{
		name:      "scepter-tun",
		mtu:       defaultMTU,
		closedCh:  make(chan struct{}),
		inboundCh: make(chan nePacket, 1024),
	}
}

func (t *NEPacketTun) Configure(name string, mtu uint32) {
	if name != "" {
		t.name = name
	}
	if mtu > 0 {
		t.mtu = mtu
	}
}

func (t *NEPacketTun) SetOutput(fn OutputPacketFn) {
	t.outputMu.Lock()
	defer t.outputMu.Unlock()
	t.output = fn
}

// InjectPacket provides inbound IP packets coming from NEPacketTunnelFlow.
// data must be a raw IP packet (IPv4 or IPv6) without any utun prefix.
func (t *NEPacketTun) InjectPacket(data []byte, protocolFamily int) {
	if len(data) == 0 {
		return
	}

	cp := make([]byte, len(data))
	copy(cp, data)

	pkt := nePacket{family: protocolFamily, ip: cp}
	select {
	case t.inboundCh <- pkt:
	default:
		// Avoid blocking the NE packet pump if sing-box can't keep up.
	}
}

func (t *NEPacketTun) Read(p []byte) (n int, err error) {
	select {
	case <-t.closedCh:
		return 0, os.ErrClosed
	case pkt := <-t.inboundCh:
		if pkt.ip == nil {
			return 0, os.ErrClosed
		}

		need := packetOffset + len(pkt.ip)
		if len(p) < need {
			return 0, io.ErrShortBuffer
		}

		// 4-byte utun prefix: [0,0,0, AF_INET|AF_INET6]
		// sing-tun System stack strips this internally (PacketOffset).
		switch pkt.family {
		case 6:
			p[0] = 0
			p[1] = 0
			p[2] = 0
			p[3] = byte(unix.AF_INET6)
		default:
			p[0] = 0
			p[1] = 0
			p[2] = 0
			p[3] = byte(unix.AF_INET)
		}
		copy(p[packetOffset:packetOffset+len(pkt.ip)], pkt.ip)
		return need, nil
	}
}

func (t *NEPacketTun) Write(p []byte) (n int, err error) {
	if len(p) < packetOffset {
		return 0, errors.New("tun: short packet")
	}
	ip := p[packetOffset:]
	if len(ip) == 0 {
		return len(p), nil
	}

	// Determine family from utun prefix.
	family := 4
	switch p[3] {
	case byte(unix.AF_INET6):
		family = 6
	default:
		family = 4
	}

	t.emitIP(ip, family)
	return len(p), nil
}

func (t *NEPacketTun) emitIP(ip []byte, family int) {
	t.outputMu.RLock()
	out := t.output
	t.outputMu.RUnlock()
	if out == nil || len(ip) == 0 {
		return
	}
	cp := make([]byte, len(ip))
	copy(cp, ip)
	out(cp, family)
}

func (t *NEPacketTun) Name() (string, error) {
	return t.name, nil
}

func (t *NEPacketTun) Start() error {
	t.startGVisorPumps()
	return nil
}

func (t *NEPacketTun) Close() error {
	t.closeOnce.Do(func() {
		t.endpointMu.Lock()
		cancel := t.cancel
		t.endpointMu.Unlock()
		if cancel != nil {
			cancel()
		}
		close(t.closedCh)
		t.closeGVisorEndpoint()
	})
	return nil
}

func (t *NEPacketTun) UpdateRouteOptions(tunOptions tun.Options) error {
	// Routing is controlled externally by Network Extension settings.
	_ = tunOptions
	return nil
}

// Compile-time interface checks.
var _ io.ReadWriter = (*NEPacketTun)(nil)
var _ tun.Tun = (*NEPacketTun)(nil)
