# Scepter

**EN** | [RU](#ru)

GPL-3.0 open-source fork / analog of [Throne](https://github.com/throneproj/Throne): Qt6 desktop GUI + Go core embedding [sing-box](https://github.com/SagerNet/sing-box), with **macOS TUN done the Apple way** (Network Extension Packet Tunnel Provider).

> Provisional name. Rename is welcome before public launch.

## Goals

- **macOS-first** real tunnel mode (not System Proxy–only MVP)
- Proper privilege model: no setuid Core inside the `.app`, no Terminal/`osascript` escalation UX
- Thin Qt6 GUI; Go daemon/library for proxy logic
- Prefer **upstream sing-box**; document temporary Throne forks only if needed for feature parity
- Windows / Linux later

## macOS TUN / Network Extension (hard requirements)

Working tunnel on modern macOS requires:

| Requirement | Why |
|---|---|
| **Apple Developer Program** membership | Packet Tunnel entitlements are not available ad-hoc |
| App ID + **Network Extension** capability (`packet-tunnel-provider`) | Apple-correct VPN path |
| **App Group** | Share config / socket paths between GUI and extension |
| Provisioning profiles (dev + release) | Sign appex + containing app |
| **Developer ID** + **notarization** (outside Mac App Store) | Gatekeeper / distribution |
| Native (Swift/ObjC++) host for `NETunnelProviderManager` | Qt alone cannot configure NE |

See [ARCHITECTURE.md](ARCHITECTURE.md) for process boundaries and rationale.

## Build status (Phase 1)

Compilable skeleton with real Xcode targets + Go `c-archive` stub ABI. VPN will not run until you set a **Team ID** and provision Network Extension + App Groups.

| Piece | Status |
|---|---|
| Go `libscepter_core.a` (stub engine) | Builds (`./daemon/core/scripts/build_carchive.sh`) |
| Xcode app + Packet Tunnel appex | Builds unsigned (`xcodegen` + `xcodebuild`) |
| Swift packet pump ↔ Go ABI | Wired (stub echoes packets) |
| Qt6 desktop shell + NE bridge | Builds (`cmake` + Ninja); Start/Stop wired to `ScepterNEBridge` |
| sing-box embed | TODO — ABI shaped for clean plug-in |

### Identifiers (App Store Connect / portal)

ASC app record alone is **not** enough for Network Extension signing. Owner/admin must also create App IDs + App Group under **Certificates, Identifiers & Profiles**.

| Item | Value |
|---|---|
| Display name | Time2VPN / time2vpn (“VPN with TUN”) |
| App (main) | `com.time2map.vpn` |
| Tunnel appex | `com.time2map.vpn.tunnel` *(conventional — create on developer.apple.com if missing)* |
| App Group | `group.com.time2map.vpn` *(create/enable and assign to both App IDs)* |
| ASC Apple ID | `6792749221` |
| SKU | `vpnwithtun` |
| `DEVELOPMENT_TEAM` | empty — set in Xcode (do not invent) |

#### Portal checklist (owner/admin)

1. **App ID** `com.time2map.vpn` — enable **Network Extensions** (Packet Tunnel) + **App Groups**.
2. **App ID** `com.time2map.vpn.tunnel` — enable Packet Tunnel + App Groups (required for the appex; ASC does not create this automatically).
3. **App Group** `group.com.time2map.vpn` — create and assign to **both** App IDs.
4. Without the extension App ID + shared group, Xcode Signing for Packet Tunnel will still fail.

### How to set Team ID in Xcode

1. `open apps/macos-tunnel/Scepter.xcodeproj` (generate first — see below).
2. Select project **Scepter** → targets **Scepter** and **PacketTunnel**.
3. Signing & Capabilities → **Automatically manage signing** → pick your **paid Program** team (not Personal Team).
4. Ensure capabilities: **Network Extensions** (Packet Tunnel) + **App Groups** (`group.com.time2map.vpn`).
5. On [developer.apple.com](https://developer.apple.com): complete the portal checklist above if Xcode cannot create the IDs.
6. Real Team ID is 10 characters under Membership details — optional: set `DEVELOPMENT_TEAM` in `apps/macos-tunnel/project.yml`, then `xcodegen generate`.

Do not commit secrets / `.p12` / provisioning profiles.

### Troubleshooting: only Personal Team in Signing picker

Network Extension **requires** a paid Apple Developer Program team. Personal Team cannot provision Packet Tunnel.

If Accounts shows an org team (Admin) but Signing & Capabilities only lists Personal Team:

| Likely cause | What to do |
|---|---|
| Membership is **Individual** (ASC Admin ≠ Program signing access) | Convert to **Organization**, or Account Holder signs |
| Missing **Access to Certificates, Identifiers & Profiles** | App Store Connect → Users and Access → enable for your user |
| Expired Program / pending agreements | Renew + accept on developer.apple.com |
| No Apple Development cert locally | Accounts → team → Manage Certificates → + → Apple Development |
| Stale account cache | Remove Apple ID in Accounts, re-add; reopen project |

Full click-by-click: [apps/macos-tunnel/README.md](apps/macos-tunnel/README.md) → **Only Personal Team visible**.

### Desktop deps (Homebrew, arm64)

Qt is the **portable UI**. macOS TUN still needs the Swift Network Extension host (`apps/macos-tunnel`); Windows/Linux will use other privileged helpers later.

```bash
# Desktop / Qt toolchain (once)
brew install cmake ninja pkg-config qtbase qttools

# Core / NE host tools (once; often already present)
brew install go xcodegen protobuf
# Optional: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

| Tool | Path after install (Apple Silicon) |
|---|---|
| `qmake` / `qmake6` | `/opt/homebrew/opt/qtbase/bin/qmake` (also `/opt/homebrew/bin/qmake`) |
| `qtpaths` / `qtpaths6` | `/opt/homebrew/opt/qtbase/bin/qtpaths` |
| `CMAKE_PREFIX_PATH` | `$(brew --prefix qtbase)` — e.g. `/opt/homebrew/opt/qtbase` |
| Qt version (checked) | **6.11.1** via `qtbase` + `qttools` (modular; prefer over full `qt` / WebEngine) |

`brew install qt` (alias `qt@6`) also provides Qt 6.11.x but pulls many extra modules.

### Build order

```bash
# One-shot helper (NE / Go path):
./scripts/build_phase1.sh

# Or manually:
# 1) Go c-archive (arm64 default; ARCH=amd64 or ARCH=arm64,amd64 for universal)
cd daemon/core && ./scripts/build_carchive.sh

# 2) Generate Xcode project (Swift NE host — keep this; do not replace with Qt)
cd ../apps/macos-tunnel && xcodegen generate
open Scepter.xcodeproj
# → set Team → Product → Build / Run

# 3) Qt desktop shell (Time2VPN window + NE bridge on macOS)
cmake -S apps/desktop -B build/desktop -G Ninja \
  -DCMAKE_PREFIX_PATH="$(brew --prefix qtbase)" \
  -DSCEPTER_ENABLE_QT=ON \
  -DSCEPTER_ENABLE_NE_BRIDGE=ON
cmake --build build/desktop
./build/desktop/scepter_desktop

# 4) Optional: protobuf stubs
./scripts/generate_proto.sh
```

Details: [apps/desktop/README.md](apps/desktop/README.md).

Unsigned compile check (no Team yet):

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd apps/macos-tunnel
xcodebuild -scheme Scepter -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED=NO build
```

### Layout

```
apps/desktop/          Qt6 Time2VPN shell + macOS ObjC++ NE bridge (ScepterNEBridge)
apps/macos-tunnel/     XcodeGen project: Scepter.app + PacketTunnel.appex (NE host — keep)
daemon/core/           Go module, cgo ABI, c-archive build
protocol/scepter/v1/   scepter.v1 protobuf
docs/                  porting / sing-box fork notes
```

### Architecture: Swift NE vs Qt UI

| Layer | Role |
|---|---|
| **Qt (`apps/desktop`)** | Cross-platform UI (profiles, Start/Stop). Portable to Windows/Linux later. |
| **Swift NE host (`apps/macos-tunnel`)** | Required on macOS: installs/starts Packet Tunnel via `NETunnelProviderManager`. |
| **Packet Tunnel `.appex`** | Owns TUN / `NEPacketTunnelFlow` + Go `c-archive` (sing-box). |
| **Windows/Linux (later)** | Different privileged helpers — not Network Extension; same Qt UI + protobuf control API. |

Qt Start/Stop buttons call `apps/desktop/src/macos/ScepterNEBridge.h` (`scepter_ne_start` / `stop` / `write_active_config`). Runtime VPN still needs a signed Team ID + App Group. Full Throne-like profile UI is the next port step (`docs/PORT_FROM_THRONE.md`).

## Relation to Throne

- **License**: GPL-3.0 inherited intentionally (copy of Throne’s `LICENSE`).
- **Not** a blind code dump: clean skeleton + porting map in `docs/PORT_FROM_THRONE.md`.
- Concepts reused later: profile/route SQLite ideas, protobuf-style control API, sing-box config generation patterns.

## License

[GNU GPL v3](LICENSE)

---

<a id="ru"></a>

# Scepter (RU)

GPL-3.0 форк / аналог [Throne](https://github.com/throneproj/Throne): тонкий Qt6 GUI + Go-ядро на базе sing-box, с **нормальным TUN на macOS** через Network Extension (Packet Tunnel Provider).

> Имя временное. Можно переименовать до публичного релиза.

## Цели

- Сначала **macOS**, и сразу **рабочий туннель** (не MVP только на System Proxy)
- Без setuid внутри `.app` и без эскалации через Terminal / `osascript`
- Qt6 — UI; Go — прокси-логика
- По возможности **upstream sing-box**; форки Throne — только если нужны для паритета фич

## Статус Phase 1

Собираются Go `c-archive` (stub), Xcode-проект (app + Packet Tunnel) и **Qt6-оболочка** (`apps/desktop`). Для запуска VPN нужно выставить **Team ID** платной команды Apple Developer Program в Xcode и включить Network Extension + App Groups.

### Зависимости desktop (Homebrew, arm64)

Qt — **переносимый UI**. TUN на macOS по-прежнему требует Swift Network Extension (`apps/macos-tunnel`); Windows/Linux позже — свои privileged helpers.

```bash
brew install cmake ninja pkg-config qtbase qttools
brew install go xcodegen protobuf   # если ещё нет
```

| Инструмент | Путь (Apple Silicon) |
|---|---|
| `qmake` / `qtpaths` | `/opt/homebrew/opt/qtbase/bin/qmake`, `.../qtpaths` |
| `CMAKE_PREFIX_PATH` | `$(brew --prefix qtbase)` |
| Версия Qt | **6.11.1** (`qtbase` + `qttools`) |

### Сборка Qt-приложения

```bash
cmake -S apps/desktop -B build/desktop -G Ninja \
  -DCMAKE_PREFIX_PATH="$(brew --prefix qtbase)" \
  -DSCEPTER_ENABLE_QT=ON \
  -DSCEPTER_ENABLE_NE_BRIDGE=ON
cmake --build build/desktop
./build/desktop/scepter_desktop
```

Подробнее: [apps/desktop/README.md](apps/desktop/README.md).

### Архитектура: Swift NE vs Qt UI

| Слой | Роль |
|---|---|
| **Qt (`apps/desktop`)** | Кроссплатформенный UI; позже Windows/Linux |
| **Swift NE host** | Обязателен на macOS для Packet Tunnel |
| **`.appex` + Go** | TUN и sing-box in-process |
| **Windows/Linux** | Другие helpers; тот же Qt + protobuf |

### Идентификаторы (как в App Store Connect)

| Что | Значение |
|---|---|
| Display name | Time2VPN / time2vpn |
| App | `com.time2map.vpn` |
| Tunnel appex | `com.time2map.vpn.tunnel` |
| App Group | `group.com.time2map.vpn` |
| ASC Apple ID | `6792749221` |
| SKU | `vpnwithtun` |
| `DEVELOPMENT_TEAM` | пусто — задать в Xcode |

Запись приложения в App Store Connect **недостаточна**. Владелец/админ на [developer.apple.com](https://developer.apple.com) → **Certificates, Identifiers & Profiles** должен создать:

1. App ID `com.time2map.vpn` с Network Extension (Packet Tunnel) + App Groups  
2. App ID `com.time2map.vpn.tunnel` с Packet Tunnel + App Groups  
3. App Group `group.com.time2map.vpn`, назначенный **обоим** App ID  

Без appex App ID и группы подпись Network Extension всё равно упадёт. Подробности — в английской секции и в [ARCHITECTURE.md](ARCHITECTURE.md).

### Только Personal Team в Signing & Capabilities

**Personal Team нельзя** использовать для Packet Tunnel / Network Extension — нужна оплаченная Program-команда.

Если в Settings → Accounts команда видна (Admin), а в Team dropdown проекта её нет — чаще всего: членство **Individual** (Admin в App Store Connect ≠ доступ к подписи), нет галочки **Access to Certificates, Identifiers & Profiles**, или не создан сертификат Apple Development. Пошагово: [apps/macos-tunnel/README.md](apps/macos-tunnel/README.md).

## Лицензия

[GNU GPL v3](LICENSE)
