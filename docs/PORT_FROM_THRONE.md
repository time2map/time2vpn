# Porting map: Throne → Scepter

Do **not** copy the Throne tree wholesale. Port by concern.

| Concern | Throne location (reference) | Scepter target | Notes |
|---|---|---|---|
| License | `LICENSE` | `LICENSE` | **Copied** GPL-3.0 verbatim |
| Control RPC idea | `core/server/gen/libcore.proto` | `protocol/scepter/v1/core.proto` | Redesigned; versioned; drop kitchen-sink LoadConfig |
| Go core / sing-box embed | `core/server/` | `daemon/core/` | Prefer upstream sing-box; forks only if documented |
| TUN config generation | `generate.cpp` (+ related) | Future: `daemon/core` + Qt config builder | Regenerate for NE inbound, not setuid utun |
| macOS escalation | `src/sys/macos/MacOS.cpp` | **Do not port** | Replaced by NE / optional SMAppService |
| macOS deploy / codesign | `script/deploy_macos.sh` | `scripts/` (new) | Developer ID + notarization + appex |
| Qt UI / profiles / SQLite | `src/` UI + DB | `apps/desktop` | Concepts yes; rewrite against new IPC |
| Routing / rule sets | Throne route profiles | SQLite + sing-box route JSON | Port data model carefully |
| Extra Core / Xray paths | Throne Extra Core | Deferred | Keep Phase 1 sing-box-only if possible |

## Already done in this bootstrap

- GPL license copy
- Architecture decision recorded
- Empty module/layout stubs
- Cleaner proto sketch
- Qt6 desktop shell builds with Start/Stop → `ScepterNEBridge` (Throne-like profile UI still TODO)

## Explicitly not copied

- Entire Qt source tree
- setuid / osascript helpers
- Ad-hoc signing scripts as the product path
- Vendored sing-box forks (add under `third_party/` only when justified)
