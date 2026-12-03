package box

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync"

	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/control"
	"github.com/sagernet/sing/common/logger"
	"github.com/sagernet/sing/common/x/list"
	tun "github.com/sagernet/sing-tun"
	"golang.org/x/sys/unix"
)

// NEPlatformInterface is a sing-box adapter.PlatformInterface for macOS NE.
//
// Mirrors sing-box-for-apple / Libbox behaviour:
//   - UsePlatformNetworkInterfaces = true so NetworkManager.networkInterfaces is populated
//     (required by DialParallelInterface when PlatformInterface is present)
//   - DefaultInterfaceMonitor picks the physical uplink (en0/en1), never utun
//   - AutoDetectInterfaceControl binds sockets to that uplink via IP_BOUND_IF
type NEPlatformInterface struct {
	tun *NEPacketTun

	networkManager adapter.NetworkManager

	monitorOnce sync.Once
	monitor     *neInterfaceMonitor
}

func NewNEPlatformInterface(tun *NEPacketTun) *NEPlatformInterface {
	return &NEPlatformInterface{tun: tun}
}

func (p *NEPlatformInterface) Initialize(networkManager adapter.NetworkManager) error {
	p.networkManager = networkManager
	if p.monitor != nil {
		p.monitor.networkManager = networkManager
	}
	return nil
}

func (p *NEPlatformInterface) UsePlatformAutoDetectInterfaceControl() bool {
	// Bind outbound sockets to the physical NIC so QUIC/TCP never loops into utun.
	return true
}

func (p *NEPlatformInterface) AutoDetectInterfaceControl(fd int) error {
	iface := p.defaultInterface()
	if iface == nil {
		return tun.ErrNoRoute
	}
	return bindFDToInterface(fd, iface.Index)
}

func (p *NEPlatformInterface) UsePlatformInterface() bool {
	return true
}

func (p *NEPlatformInterface) OpenInterface(options *tun.Options, platformOptions option.TunPlatformOptions) (tun.Tun, error) {
	_ = platformOptions
	if options == nil {
		return nil, errors.New("platform: tun options is nil")
	}
	if p.tun == nil {
		return nil, errors.New("platform: tun is nil")
	}
	name := options.Name
	if name == "" {
		name = "scepter-tun"
	}
	p.tun.Configure(name, options.MTU)
	if options.InterfaceMonitor != nil {
		options.InterfaceMonitor.RegisterMyInterface(name)
	}
	return p.tun, nil
}

func (p *NEPlatformInterface) ProcessPlatformOptions(options option.TunPlatformOptions) error {
	_ = options
	return nil
}

func (p *NEPlatformInterface) UsePlatformDefaultInterfaceMonitor() bool {
	return true
}

func (p *NEPlatformInterface) CreateDefaultInterfaceMonitor(logger logger.Logger) tun.DefaultInterfaceMonitor {
	_ = logger
	p.monitorOnce.Do(func() {
		p.monitor = newNEInterfaceMonitor(p.networkManager)
	})
	if p.networkManager != nil {
		p.monitor.networkManager = p.networkManager
	}
	return p.monitor
}

func (p *NEPlatformInterface) UsePlatformNetworkInterfaces() bool {
	// Critical: when false, NetworkManager.UpdateInterfaces only refreshes the
	// InterfaceFinder and never fills networkInterfaces — DialParallelInterface
	// then fails with "no available network interface".
	return true
}

func (p *NEPlatformInterface) NetworkInterfaces() ([]adapter.NetworkInterface, error) {
	return listPhysicalNetworkInterfaces()
}

func (p *NEPlatformInterface) UnderNetworkExtension() bool {
	return true
}

func (p *NEPlatformInterface) NetworkExtensionIncludeAllNetworks() bool {
	return false
}

func (p *NEPlatformInterface) ClearDNSCache() {
}

func (p *NEPlatformInterface) RequestPermissionForWIFIState() error {
	return nil
}

func (p *NEPlatformInterface) ReadWIFIState(ctx context.Context) adapter.WIFIState {
	_ = ctx
	return adapter.WIFIState{}
}

func (p *NEPlatformInterface) UsePlatformWIFIMonitor() bool {
	return false
}

func (p *NEPlatformInterface) UsePlatformNotification() bool {
	return false
}

func (p *NEPlatformInterface) SendNotification(notification *adapter.Notification) error {
	_ = notification
	return nil
}

func (p *NEPlatformInterface) CancelNotification(identifier string, typeID int32) error {
	_ = identifier
	_ = typeID
	return nil
}

func (p *NEPlatformInterface) UsePlatformNeighborResolver() bool {
	return false
}

func (p *NEPlatformInterface) StartNeighborMonitor(listener adapter.NeighborUpdateListener) error {
	_ = listener
	return os.ErrInvalid
}

func (p *NEPlatformInterface) CloseNeighborMonitor(listener adapter.NeighborUpdateListener) error {
	_ = listener
	return nil
}

func (p *NEPlatformInterface) UsePlatformShell() bool {
	return false
}

func (p *NEPlatformInterface) CheckPlatformShell() error {
	return nil
}

func (p *NEPlatformInterface) OpenShellSession(user *adapter.PlatformUser, command string, env []string, term string, rows int32, cols int32) (adapter.ShellSession, error) {
	_ = user
	_ = command
	_ = env
	_ = term
	_ = rows
	_ = cols
	return nil, os.ErrInvalid
}

func (p *NEPlatformInterface) LookupUser(username string) (*adapter.PlatformUser, error) {
	_ = username
	return nil, os.ErrInvalid
}

func (p *NEPlatformInterface) LookupSFTPServer() (string, error) {
	return "", os.ErrInvalid
}

func (p *NEPlatformInterface) ReadSystemSSHHostKey() ([]byte, error) {
	return nil, os.ErrInvalid
}

func (p *NEPlatformInterface) TailscaleHostname() string {
	return ""
}

func (p *NEPlatformInterface) UsePlatformBridge() bool {
	return false
}

func (p *NEPlatformInterface) CreateBridge(options adapter.BridgeOptions) (adapter.BridgeSession, error) {
	_ = options
	return nil, os.ErrInvalid
}

func (p *NEPlatformInterface) MyInterfaceAddress() []netip.Addr {
	// Packets injected via NEPacketTunnelFlow are sourced from the TUN address
	// (10.255.0.1/30). sing-box only runs process search for "local" sources;
	// without this, per-app rules never match tunnel traffic.
	return []netip.Addr{
		netip.MustParseAddr("10.255.0.1"),
		netip.MustParseAddr("10.255.0.2"),
	}
}

func (p *NEPlatformInterface) defaultInterface() *control.Interface {
	if p.monitor == nil {
		return nil
	}
	return p.monitor.DefaultInterface()
}

// --- Default interface monitor ------------------------------------------------

type neInterfaceMonitor struct {
	networkManager adapter.NetworkManager

	access           sync.Mutex
	defaultInterface *control.Interface
	callbacks        list.List[tun.DefaultInterfaceUpdateCallback]
	myInterfaces     []string
}

func newNEInterfaceMonitor(networkManager adapter.NetworkManager) *neInterfaceMonitor {
	return &neInterfaceMonitor{networkManager: networkManager}
}

func (m *neInterfaceMonitor) Start() error {
	if m.networkManager != nil {
		if err := m.networkManager.UpdateInterfaces(); err != nil {
			return err
		}
	}

	chosen, err := resolvePhysicalDefaultInterface(m.networkManager)
	if err != nil {
		return err
	}

	m.access.Lock()
	m.defaultInterface = chosen
	callbacks := m.callbacks.Array()
	m.access.Unlock()

	if chosen != nil {
		for _, callback := range callbacks {
			callback(chosen, 0)
		}
	}
	return nil
}

func (m *neInterfaceMonitor) Close() error {
	return nil
}

func (m *neInterfaceMonitor) DefaultInterface() *control.Interface {
	m.access.Lock()
	defer m.access.Unlock()
	return m.defaultInterface
}

func (m *neInterfaceMonitor) OverrideAndroidVPN() bool {
	return false
}

func (m *neInterfaceMonitor) AndroidVPNEnabled() bool {
	return false
}

func (m *neInterfaceMonitor) RegisterCallback(callback tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] {
	m.access.Lock()
	defer m.access.Unlock()
	return m.callbacks.PushBack(callback)
}

func (m *neInterfaceMonitor) UnregisterCallback(element *list.Element[tun.DefaultInterfaceUpdateCallback]) {
	m.access.Lock()
	defer m.access.Unlock()
	m.callbacks.Remove(element)
}

func (m *neInterfaceMonitor) RegisterMyInterface(interfaceName string) {
	m.access.Lock()
	defer m.access.Unlock()
	m.myInterfaces = append(m.myInterfaces, interfaceName)
}

func (m *neInterfaceMonitor) MyInterfaces() []string {
	m.access.Lock()
	defer m.access.Unlock()
	return append([]string(nil), m.myInterfaces...)
}

// --- Physical interface discovery --------------------------------------------

func listPhysicalNetworkInterfaces() ([]adapter.NetworkInterface, error) {
	netIfs, err := net.Interfaces()
	if err != nil {
		return nil, err
	}
	out := make([]adapter.NetworkInterface, 0, len(netIfs))
	for _, netIf := range netIfs {
		if isTunnelOrLoopback(netIf.Name) {
			continue
		}
		if netIf.Flags&net.FlagUp == 0 {
			continue
		}
		iif, err := control.InterfaceFromNet(netIf)
		if err != nil {
			continue
		}
		out = append(out, adapter.NetworkInterface{
			Interface: iif,
			Type:      classifyInterfaceType(netIf.Name),
		})
	}
	return out, nil
}

func resolvePhysicalDefaultInterface(networkManager adapter.NetworkManager) (*control.Interface, error) {
	var candidates []control.Interface

	if networkManager != nil {
		for _, ni := range networkManager.NetworkInterfaces() {
			if isTunnelOrLoopback(ni.Name) {
				continue
			}
			if ni.Flags&net.FlagUp == 0 {
				continue
			}
			candidates = append(candidates, ni.Interface)
		}
		if len(candidates) == 0 {
			// Finder is refreshed by UpdateInterfaces on Darwin; use it as fallback.
			if finder := networkManager.InterfaceFinder(); finder != nil {
				for _, it := range finder.Interfaces() {
					if isTunnelOrLoopback(it.Name) {
						continue
					}
					if it.Flags&net.FlagUp == 0 {
						continue
					}
					candidates = append(candidates, it)
				}
			}
		}
	}

	if len(candidates) == 0 {
		listed, err := listPhysicalNetworkInterfaces()
		if err != nil {
			return nil, err
		}
		for _, ni := range listed {
			candidates = append(candidates, ni.Interface)
		}
	}

	chosen := pickPreferredUplink(candidates)
	if chosen == nil {
		return nil, nil
	}
	c := *chosen
	return &c, nil
}

func pickPreferredUplink(candidates []control.Interface) *control.Interface {
	if len(candidates) == 0 {
		return nil
	}

	score := func(it control.Interface) int {
		s := 0
		name := it.Name
		if strings.HasPrefix(name, "en") {
			s += 100
		}
		if name == "en0" {
			s += 50
		}
		if it.Flags&net.FlagRunning != 0 {
			s += 20
		}
		for _, prefix := range it.Addresses {
			addr := prefix.Addr()
			if addr.Is4() && !addr.IsLinkLocalUnicast() && !addr.IsLoopback() {
				s += 30
				break
			}
		}
		return s
	}

	best := candidates[0]
	bestScore := score(best)
	for _, it := range candidates[1:] {
		if sc := score(it); sc > bestScore {
			best = it
			bestScore = sc
		}
	}
	return &best
}

func isTunnelOrLoopback(name string) bool {
	switch {
	case name == "lo0", name == "lo":
		return true
	case strings.HasPrefix(name, "utun"):
		return true
	case strings.HasPrefix(name, "ipsec"):
		return true
	case strings.HasPrefix(name, "awdl"):
		return true
	case strings.HasPrefix(name, "llw"):
		return true
	case strings.HasPrefix(name, "gif"):
		return true
	case strings.HasPrefix(name, "stf"):
		return true
	case strings.HasPrefix(name, "anpi"):
		return true
	case strings.HasPrefix(name, "bridge"):
		return true
	case strings.HasPrefix(name, "ap"):
		return true
	case strings.Contains(name, "scepter"):
		return true
	default:
		return false
	}
}

func classifyInterfaceType(name string) C.InterfaceType {
	switch {
	case strings.HasPrefix(name, "en"):
		// On Darwin, en0 is usually Wi-Fi on portables and Ethernet on desktops.
		// Libbox gets this from NWPath; we approximate as Wi-Fi for en*.
		return C.InterfaceTypeWIFI
	case strings.HasPrefix(name, "eth"):
		return C.InterfaceTypeEthernet
	case strings.HasPrefix(name, "pdp_ip"), strings.HasPrefix(name, "cellular"):
		return C.InterfaceTypeCellular
	default:
		return C.InterfaceTypeOther
	}
}

func bindFDToInterface(fd int, interfaceIndex int) error {
	if interfaceIndex <= 0 {
		return os.ErrInvalid
	}
	// Dual-stack: set both. Ignoring errors on the "wrong" family is fine.
	_ = unix.SetsockoptInt(fd, unix.IPPROTO_IP, unix.IP_BOUND_IF, interfaceIndex)
	_ = unix.SetsockoptInt(fd, unix.IPPROTO_IPV6, unix.IPV6_BOUND_IF, interfaceIndex)
	return nil
}

// Compile-time interface checks.
var (
	_ adapter.PlatformInterface     = (*NEPlatformInterface)(nil)
	_ tun.DefaultInterfaceMonitor   = (*neInterfaceMonitor)(nil)
)
