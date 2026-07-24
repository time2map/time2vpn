# Scepter Architecture (macOS-first)

## Verdict (preferred TUN model)

**Primary:** macOS **Network Extension — Packet Tunnel Provider** (App Extension / `.appex` in v1).

**Process model (ONE preferred choice):**

> **Go / sing-box runs in-process inside the Packet Tunnel Provider**, linked as a Go `c-archive` (C ABI) called from Swift. The Qt GUI never opens a raw `utun`. Apple’s `NEPacketTunnelFlow` is bridged into sing-box via a small adapter; the system VPN settings API owns routes/DNS.

**Why this model (not XPC-every-packet to a separate Go daemon):**

1. Packet path must stay in the extension: `NEPacketTunnelFlow` has no portable “hand FD to another process” for a classic kernel `utun`.
2. Shipping every IP packet over XPC to an external helper adds latency, copies, and a second trust boundary for little gain.
3. Crash and lifecycle match VPN: tunnel up ⇒ core up; tunnel down ⇒ core down.
4. Qt is a poor NE host; a thin Swift/ObjC++ layer already must exist — co-locating the core there is the usual production pattern (Clash/Meta-family NE ports, commercial clients, etc.).

**Fallback if NE + Go/CGO slips schedule (still real TUN):** signed **Privileged Helper** (`SMAppService` / launchd) creating `utun` without setuid-in-`.app`, clear Authorization / install UX, same protobuf control API. **Upgrade path:** keep `daemon/core` API stable; Phase-NE moves the same library behind Packet Tunnel instead of privileged `utun`.

System Proxy-only MVP is explicitly out of scope for Phase 1.

---

## Process / extension boundaries

```mermaid
flowchart TB
  subgraph userSpace["User session"]
    GUI["apps/desktop Qt6 GUI"]
    Host["Swift/ObjC++ NE host<br/>NETunnelProviderManager"]
    SQLite["App Group container<br/>SQLite profiles + config JSON"]
  end

  subgraph appex["Packet Tunnel Provider .appex"]
    PTP["Swift PacketTunnelProvider"]
    Flow["NEPacketTunnelFlow"]
    Bridge["C ABI bridge / NE flow adapter"]
    Core["Go c-archive: sing-box + Scepter IPC"]
  end

  subgraph apple["System"]
    VPN["macOS VPN stack / routes / DNS"]
  end

  GUI -->|"ObjC++ bridge / XPC control"| Host
  GUI -->|"read/write profiles"| SQLite
  Host -->|"saveToPreferences / startTunnel"| VPN
  Host -->|"write start options + config path"| SQLite
  VPN -->|"loads appex"| PTP
  PTP -->|"setTunnelNetworkSettings"| VPN
  PTP --> Bridge
  Bridge --> Flow
  Bridge --> Core
  SQLite -->|"load config on start"| Core
  GUI -.->|"optional status via App Group / Darwin notify"| PTP
```

**Control plane (low frequency):** GUI ↔ host ↔ `NETunnelProviderManager` + shared App Group files / optional Unix socket in the group container.

**Data plane (high frequency):** `NEPacketTunnelFlow` ↔ Go adapter ↔ sing-box — **in-process only**.

---

## Component responsibilities

| Component | Role |
|---|---|
| `apps/desktop` | Profiles, routes, UI, start/stop tunnel requests; **no** raw TUN |
| NE host (Swift, same Xcode project as appex) | Install/enable VPN config, start/stop, status |
| `apps/macos-tunnel` Packet Tunnel Provider | Own tunnel lifecycle, apply `NEPacketTunnelNetworkSettings`, run Go core |
| `daemon/core` | sing-box embed; build as CLI (dev) **and** `c-archive` (NE) |
| `protocol/` | Versioned protobuf control API (inspired by Throne `libcore.proto`, cleaned) |
| SQLite | Profiles / route sets / settings (Throne concepts; fresh schema) |

---

## Privileges, signing, entitlements (hard requirements)

These are not optional for the NE path:

1. **Apple Developer Program** (paid team).
2. App identifiers (Time2VPN / ASC `com.time2map.vpn`, Apple ID `6792749221`):
   - `com.time2map.vpn` (containing app)
   - `com.time2map.vpn.tunnel` (Packet Tunnel appex — must be created on the developer portal; ASC does not auto-create it)
3. Entitlements (illustrative):
   - `com.apple.developer.networking.networkextension` → `packet-tunnel-provider`
   - `com.apple.security.application-groups` → `group.com.time2map.vpn` (assign to both App IDs)
   - App Sandbox as required for the chosen distribution channel
4. Provisioning profiles for app + appex (Development / Developer ID or Mac App Store).
5. **Developer ID Application** (+ **Hardened Runtime**) and **notarization** for direct download; or MAS pipeline.
6. Users grant VPN permission once in System Settings (standard NE UX — intentional, not a bug).

**Not acceptable for product path:** ad-hoc codesign + setuid core + Terminal Full Disk Access + `osascript` (Throne’s current macOS escalation shape).

---

## NE + userspace stack limitations (engineers must plan for)

- Extension **memory/CPU** budgets are tighter than a desktop process; keep sing-box lean (watch rule-set size, clash of heavy extras).
- No classic “open `/dev/tun` as root” story: implement an **NE flow inbound** (or reuse/adapt sing-box stack modes that can feed packet I/O from userspace).
- Debugging is harder (separate process, Console.app, `os_log`); invest in structured logging early.
- Go `c-archive` + Swift linking needs a fixed ABI surface (`scepter_core_start/stop/…`) and careful thread/JNI-free design.
- Temporary **Throne sing-box forks** only if a required protocol/path is missing upstream — track in `docs/SINGBOX_FORKS.md`; goal is minimize.

---

## IPC (protobuf)

Keep Throne’s idea (gRPC/protobuf control) but with explicit versioning:

- Package: `scepter.v1`
- Transport (Phase 1): Unix domain socket **or** length-prefixed protobuf over a socket in the App Group container (extension ↔ GUI status). Start/stop of VPN still goes through NetworkExtension APIs.
- Split concerns:
  - **VPN session:** OS-level (startTunnel / stopTunnel)
  - **Core control:** LoadConfig / QueryStats / QueryConnections / TestLatency
- See `protocol/scepter/v1/core.proto`.

Do not overload `LoadConfig` with Xray/extra-process bags the way Throne’s proto accumulated; optional extras get separate RPCs or a later `v2`.

---

## Data

- SQLite in App Group (or GUI-only DB with exported “active config” snapshot into the group before start).
- Tables: see [`docs/SCHEMA.md`](docs/SCHEMA.md) (`profiles`, `groups`, `route_profiles`, `route_rules`, `settings`).
- Config pushed to the core as **sing-box JSON** (generated), not as a live ORM view.
- **Swift host** (`apps/macos-tunnel`) owns CRUD + generation today; Qt will reuse the same schema later.

---

## Phased roadmap (Phase 1 already has macOS TUN)

### Phase 1 — TUN works, UI minimal (in progress)

1. ~~Xcode project: containing app + Packet Tunnel appex, entitlements stubs, App Group.~~ (`apps/macos-tunnel`, XcodeGen)
2. ~~Go `c-archive` with hello ABI + **packet loop stub** writing/reading `NEPacketTunnelFlow`.~~ (`daemon/core/cgo`, stub engine)
3. Wire **upstream sing-box** with a minimal TUN/stack config **or** socks-outbound through NE settings (iterate to full gVisor/system stack adapter).
4. Qt shell: list one hardcoded profile, Start/Stop calling ObjC++ host (`ScepterNEBridge` stub exists).
5. Success criteria: macOS shows VPN connected; traffic matches intended route mode for a smoke test.

### Phase 2 — Productize core API

- Full `scepter.v1` RPC; stats/connections; profile CRUD in SQLite.
- Subscription import (port carefully from Throne generators).
- Notarized Developer ID builds via CI.

### Phase 3 — Parity / platforms

- Rich Qt UI (routes editor, logs, tests).
- Evaluate System Extension variant for always-on without GUI.
- Windows/Linux TUN via platform-appropriate helpers (Wintun / nft/tun), reusing Go core.

### Parallel escape hatch (only if NE blocked)

- Privileged helper + `utun` while NE packaging unlocks — **same** `daemon/core` and proto — then delete the helper path.

---

## What we refuse vs Throne macOS path

| Throne today (summary) | Scepter |
|---|---|
| Root `utun` via setuid Core | NE Packet Tunnel (primary) |
| Ad-hoc codesign | Developer ID + NE entitlements |
| Terminal + `osascript` admin | System VPN permission + signed helper/NE install |
| Core as sibling elevated binary | Core as library inside appex (primary) |

---

## Build artifacts (intended)

```
Scepter.app/
  Contents/MacOS/Scepter          # Qt GUI (+ thin ObjC++ NE host glue)
  Contents/PlugIns/PacketTunnel.appex/
    .../PacketTunnel              # Swift + linked libscepter_core.a
  Contents/Resources/...
```

Dev-only: `scepterd` CLI for running the Go core without NE (protocol integration tests on loopback).
