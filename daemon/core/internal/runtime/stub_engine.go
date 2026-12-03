package runtime

import (
	"context"
	"fmt"
	"log/slog"
	"os"
	"sync"

	singbox "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/json"
	singservice "github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"

	corebox "github.com/scepter-app/scepter/daemon/core/internal/box"
)

// BoxEngine embeds sing-box and processes packet data through a custom
// NEPacketTunnelFlow-backed tun implementation.
type BoxEngine struct {
	mu sync.Mutex

	engine *singbox.Box
	tun    *corebox.NEPacketTun
}

func NewStubEngine() *BoxEngine {
	// Backwards compatible constructor name (CLI/dev code still calls it).
	return &BoxEngine{}
}

func (e *BoxEngine) Start(configJSON string) error {
	if err := ValidateConfigJSON(configJSON); err != nil {
		return err
	}

	e.mu.Lock()
	defer e.mu.Unlock()
	if e.engine != nil {
		return fmt.Errorf("box engine already running")
	}

	tun := corebox.NewNEPacketTun()
	platform := corebox.NewNEPlatformInterface(tun)

	ctx := context.Background()
	ctx = filemanager.WithDefault(ctx, "", "", os.Getuid(), os.Getgid())

	dnsRegistry := include.DNSTransportRegistry()
	ctx = singbox.Context(
		ctx,
		include.InboundRegistry(),
		include.OutboundRegistry(),
		include.EndpointRegistry(),
		dnsRegistry,
		include.ServiceRegistry(),
		include.CertificateProviderRegistry(),
	)

	ctx = singservice.ContextWith[adapter.PlatformInterface](ctx, platform)

	decoded, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(configJSON))
	if err != nil {
		return fmt.Errorf("decode sing-box config: %w", err)
	}

	// When PlatformInterface is present, sing-box defaults the log writer to io.Discard.
	// Prefer App Group tunnel.log (SetLogPath) so errors surface in the host UI.
	if decoded.Log == nil {
		decoded.Log = &option.LogOptions{}
	}
	if decoded.Log.Output == "" {
		decoded.Log.Output = LogOutputPath()
	}
	if decoded.Log.Level == "" {
		decoded.Log.Level = "info"
	}

	instance, err := singbox.New(singbox.Options{
		Context: ctx,
		Options: decoded,
	})
	if err != nil {
		return err
	}
	if err := instance.Start(); err != nil {
		_ = instance.Close()
		return err
	}

	e.engine = instance
	e.tun = tun
	slog.Info(
		"sing-box engine started",
		"engine_version",
		corebox.Version(),
		"config_bytes",
		len(configJSON),
	)
	return nil
}

func (e *BoxEngine) Stop() {
	e.mu.Lock()
	engine := e.engine
	tun := e.tun
	e.engine = nil
	e.tun = nil
	e.mu.Unlock()

	if engine != nil {
		_ = engine.Close()
	}
	if tun != nil {
		_ = tun.Close()
	}

	slog.Info("sing-box engine stopped")
}

func (e *BoxEngine) InputPacket(data []byte, protocolFamily int) error {
	e.mu.Lock()
	tun := e.tun
	e.mu.Unlock()
	if tun == nil || len(data) == 0 {
		return nil
	}
	tun.InjectPacket(data, protocolFamily)
	return nil
}

func (e *BoxEngine) SetOutput(fn OutputPacketFn) {
	e.mu.Lock()
	tun := e.tun
	e.mu.Unlock()
	if tun == nil {
		return
	}
	if fn == nil {
		tun.SetOutput(nil)
		return
	}
	tun.SetOutput(corebox.OutputPacketFn(fn))
}

func (e *BoxEngine) Version() string {
	return corebox.Version()
}
