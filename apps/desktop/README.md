# Scepter desktop (Qt6)

Cross-platform **UI** for Time2VPN. On macOS, TUN still requires the Swift Network Extension in `apps/macos-tunnel`; this app talks to it via `ScepterNEBridge` (`NETunnelProviderManager`). Windows/Linux will use different privileged helpers later — Qt stays the portable shell.

## Dependencies (Homebrew, Apple Silicon)

```bash
brew install cmake ninja pkg-config qtbase qttools
# Already common in this repo:
brew install go protobuf   # if missing
```

| Tool | Typical path (arm64 Homebrew) |
|---|---|
| `qmake` / `qmake6` | `/opt/homebrew/opt/qtbase/bin/qmake` (also `/opt/homebrew/bin/qmake`) |
| `qtpaths` / `qtpaths6` | `/opt/homebrew/opt/qtbase/bin/qtpaths` |
| Qt CMake package | `$(brew --prefix qtbase)` → set as `CMAKE_PREFIX_PATH` |
| Version checked | Qt **6.11.1** (`qtbase` / `qttools`) |

Full metapackage `brew install qt` (alias `qt@6`) also works but pulls WebEngine and more; modular `qtbase` + `qttools` is enough for this stub.

## Configure & build

From the repo root:

```bash
cmake -S apps/desktop -B build/desktop -G Ninja \
  -DCMAKE_PREFIX_PATH="$(brew --prefix qtbase)" \
  -DSCEPTER_ENABLE_QT=ON \
  -DSCEPTER_ENABLE_NE_BRIDGE=ON

cmake --build build/desktop
./build/desktop/scepter_desktop
```

Start/Stop call the ObjC++ bridge. Without a signed Packet Tunnel host + Team ID, start will fail at runtime — that is expected for unsigned local builds.

## Next steps (Throne-like UI)

1. Profile list + SQLite (see `docs/PORT_FROM_THRONE.md`)
2. Wire Start/Stop only after config is written to the App Group
3. Optionally embed Qt inside the Swift host app, or keep a separate Qt binary that shares the App Group
4. Windows/Linux: privileged helper + same protobuf control API — no NE bridge
