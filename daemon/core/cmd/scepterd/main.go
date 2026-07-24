// Package main is a dev-only CLI host for the Scepter core.
// Production macOS TUN embeds the same library as a c-archive inside the Packet Tunnel appex.
package main

import (
	"fmt"
	"os"

	"github.com/scepter-app/scepter/daemon/core/internal/box"
	"github.com/scepter-app/scepter/daemon/core/internal/runtime"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "version" {
		fmt.Println(box.Version())
		return
	}
	if len(os.Args) > 1 && os.Args[1] == "smoke" {
		cfg := `{"log":{"level":"info"},"inbounds":[],"outbounds":[{"type":"direct","tag":"direct"}]}`
		if len(os.Args) > 2 {
			cfg = os.Args[2]
		}
		c := runtime.New(runtime.NewStubEngine())
		if err := c.Start(cfg); err != nil {
			fmt.Fprintf(os.Stderr, "start: %v\n", err)
			os.Exit(1)
		}
		fmt.Println("smoke ok:", c.Version())
		c.Stop()
		return
	}
	fmt.Println("scepterd: sing-box CLI — subcommands: version | smoke [config.json string]")
	fmt.Println("NE c-archive: ./scripts/build_carchive.sh (see ARCHITECTURE.md)")
}
