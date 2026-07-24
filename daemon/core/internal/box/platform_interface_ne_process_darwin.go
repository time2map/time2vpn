//go:build darwin

package box

import (
	"net/netip"
	"os"
	"syscall"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
)

func (p *NEPlatformInterface) UsePlatformConnectionOwnerFinder() bool {
	// Darwin PCB lookup with TCP local-port fallback — gvisor 5-tuples often
	// miss the remote side while the local addr+port still matches.
	return true
}

func (p *NEPlatformInterface) FindConnectionOwner(request *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	if request == nil {
		return nil, os.ErrInvalid
	}
	source, err := parseNEOwnerAddrPort(request.SourceAddress, request.SourcePort)
	if err != nil {
		return nil, err
	}
	destination, err := parseNEOwnerAddrPort(request.DestinationAddress, request.DestinationPort)
	if err != nil {
		return nil, err
	}
	var network string
	switch request.IpProtocol {
	case int32(syscall.IPPROTO_TCP):
		network = "tcp"
	case int32(syscall.IPPROTO_UDP):
		network = "udp"
	default:
		return nil, process.ErrNotFound
	}

	owner, err := process.FindDarwinConnectionOwner(network, source, destination)
	if err == nil {
		return owner, nil
	}
	// TCP through NE+gvisor: remote side of the kernel PCB may not match the
	// packet 5-tuple the stack sees. Fall back to local addr+port only
	// (sing-box Darwin matcher supports this when destination is invalid).
	if network == "tcp" {
		if owner, fallbackErr := process.FindDarwinConnectionOwner(network, source, netip.AddrPort{}); fallbackErr == nil {
			return owner, nil
		}
	}
	return nil, err
}

func parseNEOwnerAddrPort(address string, port int32) (netip.AddrPort, error) {
	if port < 0 || port > 65535 {
		return netip.AddrPort{}, os.ErrInvalid
	}
	addr, err := netip.ParseAddr(address)
	if err != nil {
		return netip.AddrPort{}, err
	}
	return netip.AddrPortFrom(addr.Unmap(), uint16(port)), nil
}
