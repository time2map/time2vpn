# Time2VPN macOS tunnel (Network Extension)

Xcode project (generated): containing app **Time2VPN** (target/module still `Scepter`) + Packet Tunnel appex **PacketTunnel**.

## Profiles & routing

Throne-like CRUD is implemented in the AppKit host (not stub lists):

| Action | Where |
|---|---|
| Add / Edit / Delete profile | Toolbar **Profile** or right-click table |
| Import share link / clipboard | **Profile → Import…** (`ss://` `vmess://` `vless://` `trojan://` `hy2://` `socks://`) |
| Groups | Tabs + **Profile → Add/Rename Group** |
| Routes | Toolbar **Routing → Manage Routes…** |
| Remote rule-sets (`.srs`) | Toolbar **Routing** checkbox menu (curated) or Manage Routes table |
| Per-profile route | Profile editor → **Routing** (Default \| specific route profile) |
| Multi-outbound | Manage Routes → **Final** / rule **Outbound** = Direct / Block / Proxy (primary) **or any saved profile** |
| Per-app rules | Manage Routes → **Per-App…** (or Edit Rule → Process / Browse .app) |
| Default route | **Settings → Preferences…** (fallback when profile Routing = Default) |
| DB / config | App Group `scepter.sqlite` + `active-config.json` + `rule-sets/*.srs` — see [`docs/SCHEMA.md`](../../docs/SCHEMA.md) |

On **Start**, the active proxy profile’s **bound route** (or the app default if unbound) plus rule-sets **referenced by that route’s rules** are compiled into sing-box JSON and passed to the Packet Tunnel. Referenced secondary profiles become extra outbounds (`proxy-<id>`); the Connect profile stays tag `proxy`.

### Multi-outbound (split by destination)

Example: RU hosts → VPN profile A (static IP), everything else → profile B:

1. Save both proxy profiles.
2. Open **Routing → Manage Routes…** — it opens on the route bound to the selected proxy profile (or app Default if unbound). Confirm the banner **Editing route: …**.
3. Set **Final** to profile B (or keep **Proxy (primary)** if B is the one you Connect with).
4. Add a rule (or enable `geosite-ru` / `geoip-ru` and edit the `[auto]` outbound) pointing **Outbound** at profile A.
5. **Save**, then **Stop → Start**.

Simple Connect with one profile still works: Final = Proxy (primary), no extra profile outbounds.

### Per-app routing (Darwin process metadata)

**Per-App…** stores `[app] …` rules; the config builder emits `process_path_regex` over the `.app` bundle so Chromium **Helper** processes match (exact main-binary `process_path` alone does not). Safari also matches `com.apple.WebKit.Networking` (shared WebKit XPC — other Apple apps using it may follow the same rule).

Process ownership uses sing-box’s Darwin PCB (`net.inet.*.pcblist_n`) via `NEPlatformInterface.FindConnectionOwner`, with a TCP **local-port fallback** when the gvisor 5-tuple’s remote side does not match the kernel PCB. `MyInterfaceAddress` includes the TUN IPs (`10.255.0.1/30`) so tunnel-sourced flows are considered local for search.

**Limitation:** if the appex sandbox cannot read `pcblist_n` or map PID→path, rules fall through to geosite/geoip/`final` — sniffing alone never provides a process name. Reconnect after changing rules.

### VLESS REALITY

Share links with `security=reality` need `pbk` / `sid` / `fp` (and usually `flow=xtls-rprx-vision`). Older imports that only stored TLS+SNI produce `unknown version: 72` (ASCII `H` from an HTTP fallback) — **re-import the link** after updating the app. Hijacked DNS no longer depends on DoH-via-proxy.

### Rule-sets vs route rules (important)

Enabling a rule-set only downloads/includes it under `route.rule_set`. Traffic matching requires a `route.rules` entry that references the tag (e.g. `"rule_set": ["geosite-ru"], "outbound": "direct"`).

**Throne-like behavior in Time2VPN:** enabling a curated set from the Routing checkbox menu (or Manage Routes) auto-wires a managed `[auto] …` rule on the **route being targeted** — for the toolbar menu that is the route bound to the **currently selected proxy profile** (or the app Default if unbound). Enable/Disable in Manage Routes always wires the **route currently being edited** in that window. Other route profiles are unchanged — bind them per proxy profile so e.g. “Full Proxy” stays free of RU→direct.

| Enabled tags | Auto rule outbound |
|---|---|
| `geoip-ru`, `geosite-ru`, `geosite-category-ru`, … | **direct** (Bypass RU) |
| `geoip-ru-blocked`, `geosite-ru-blocked`, `antizapret`, … | **proxy** |
| `geoip-cn`, `geosite-cn`, … | **direct** (Bypass CN) |
| `geosite-category-anticensorship` | **proxy** (before CN direct) |
| ads / `scepter-adblocksingbox` | **block** |

Private LAN → direct is always injected by the config builder. `final` comes from the route profile (Default = **proxy**).

Custom URLs are not auto-wired — add a rule in Manage Routes → Rule-set field. Changes while the VPN is connected need **Stop → Start** (the app prompts).

### Default rule-set URLs

Seeded from Throne’s MetaCubeX catalog ([throneproj/routeprofiles](https://github.com/throneproj/routeprofiles) `srslist.h` on the `rule-set` branch) plus regional extras from the [routeprofiles release](https://github.com/throneproj/routeprofiles/releases/tag/release) / `profile` branch, and AdBlock:

- **CN / GFW**: `geoip-cn`, `geosite-cn`, `geosite-geolocation-cn`, `geosite-geolocation-!cn`, `geosite-gfw`, `geosite-greatfire`, `geosite-category-anticensorship`
- **Iran / Russia**: `geoip-ir`, `geosite-ir`, `geosite-category-ir`, `geoip-ru`, `geosite-ru`, `geosite-category-ru`, `geosite-ru-available-only-inside`, `geoip-ru-blocked`, `geosite-ru-blocked`
- **Private / ads**: `geoip-private`, `geosite-private`, `geosite-category-ads`, `geosite-category-ads-all`, `scepter-adblocksingbox`
- **Popular services**: google, telegram, netflix, youtube, facebook/meta, twitter, discord, tiktok, spotify, github, openai / AI categories, streaming & games, apple/microsoft/amazon/cloudflare, …
- **Release extras** (not in `srslist.h`): `antizapret`, `refilter-domains`, `refilter-ip`

Full Throne autocomplete is ~2174 tags — we seed a curated subset (~69). Use **Add URL…** for anything else. Downloads use jsDelivr Cloudflare (`testingcf.jsdelivr.net`) for `raw.githubusercontent.com` URLs, matching Throne’s default mirror. Filter the list in Routing when browsing.

## Identifiers

Aligned with App Store Connect (`com.time2map.vpn`, SKU `vpnwithtun`, Apple ID `6792749221`).

| Item | Value |
|---|---|
| Display name | Time2VPN |
| App bundle ID | `com.time2map.vpn` |
| Tunnel appex | `com.time2map.vpn.tunnel` |
| App Group | `group.com.time2map.vpn` |
| DEVELOPMENT_TEAM | `6U423BBFNH` (shared by both targets in `project.yml`) |

### Portal checklist (ASC alone is not enough)

Owner/admin must create these under **Certificates, Identifiers & Profiles** on [developer.apple.com](https://developer.apple.com):

1. **App ID** `com.time2map.vpn` — **Network Extensions** (Packet Tunnel) + **App Groups**
2. **App ID** `com.time2map.vpn.tunnel` — Packet Tunnel + App Groups *(conventional extension ID; ASC does not auto-create it)*
3. **App Group** `group.com.time2map.vpn` — create and assign to **both** App IDs

Without the extension App ID + shared group, Signing for the Packet Tunnel target will still fail.

## Package DMG (distribution)

From the **repo root**:

```bash
./scripts/make_dmg.sh
```

Produces `dist/Time2VPN-<version>-macos.dmg` (version from `MARKETING_VERSION` in `project.yml`).

| Env | Purpose |
|---|---|
| `SIGN_IDENTITY` | Override auto-detected `Developer ID Application: …` |
| `NOTARY_PROFILE` | Keychain profile for `xcrun notarytool` (preferred) |
| `APPLE_API_KEY` + `APPLE_API_ISSUER` + `APPLE_API_KEY_PATH` | ASC API key notarization |
| `SKIP_NOTARIZE=1` | Sign + DMG only |
| `SKIP_SIGN=1` | Convenience DMG without Developer ID (not for colleagues) |
| `DIST_DIR` | Output directory (default `dist/`) |

**Will colleagues be able to run VPN if you build now?**

- **No Developer ID + notarization on this Mac** → DMG is easy to share, but Gatekeeper / Network Extension will often fail for others. Not “works for everyone”.
- **With** Developer ID Application signing + `notarytool` + staple → colleagues typically do **not** need their own Apple Team; VPN can work if App IDs / App Group / entitlements match the portal.

The script prints RU/EN next steps when cert or notary credentials are missing. Full header comments: `scripts/make_dmg.sh`.

## Generate & open

```bash
# 1. Build Go c-archive (required before linking the appex)
cd ../../daemon/core
./scripts/build_carchive.sh

# 2. Generate Xcode project
cd ../apps/macos-tunnel
xcodegen generate
open Scepter.xcodeproj
```

## How to set Team ID in Xcode

1. Select the **Scepter** project in the navigator.
2. For targets **Scepter** and **PacketTunnel**:
   - Signing & Capabilities → check **Automatically manage signing**
   - Team → your **paid** Apple Developer Program team (not Personal Team)
3. Confirm capabilities exist (or add via “+ Capability”):
   - **Network Extensions** → Packet Tunnel
   - **App Groups** → `group.com.time2map.vpn`
4. Complete the portal checklist above if Xcode cannot create the App IDs / group.

Both targets set `DEVELOPMENT_TEAM`, `CODE_SIGN_STYLE: Automatic`, and `CODE_SIGN_IDENTITY: Apple Development` in `project.yml` (Debug and Release for Xcode). Do **not** put a Personal Team ID here — Packet Tunnel will not provision. Do **not** hardcode `Developer ID Application` in the Xcode project — that is only for `scripts/make_dmg.sh` post-sign.

### "Embedded binary is not signed with the same certificate as the parent app"

Yes — this fails the build. It means **Scepter** (host) and **PacketTunnel.appex** were signed with different identities (typical after Developer ID DMG packaging, cert revocation, or one target left on Developer ID while the other uses Apple Development).

**Fix (Xcode):**

1. `cd apps/macos-tunnel && xcodegen generate` (picks up `project.yml` signing pins).
2. **Product → Clean Build Folder** (⇧⌘K).
3. Delete DerivedData for this project:
   - Xcode → Settings → Locations → Derived Data → arrow → remove `Scepter-*`, **or**
   - `rm -rf ~/Library/Developer/Xcode/DerivedData/Scepter-*`
   - also clear local caches: `rm -rf apps/macos-tunnel/.derivedData apps/macos-tunnel/build`
4. Target **Scepter** and **PacketTunnel** → **Signing & Capabilities**:
   - same **Team** (`6U423BBFNH` / org, not Personal Team)
   - **Automatically manage signing** on
   - Signing Certificate shows **Apple Development** (not Developer ID Application)
5. If `security find-identity -v -p codesigning` shows `CSSMERR_TP_CERT_REVOKED` on Apple Development / Developer ID: Xcode → Settings → Accounts → team → **Manage Certificates…** → **+** → **Apple Development**, then remove the revoked certs from Keychain Access if they still appear.
6. **Product → Run** (Debug).

### Find the real Team ID

1. Open [developer.apple.com/account](https://developer.apple.com/account) while switched to the org team.
2. Membership details → **Team ID** (exactly 10 alphanumeric characters, e.g. `ABCD12EFGH`).
3. The string like `19108655362` in Xcode Accounts display names is **not** a Team ID.
4. Optionally set it in `project.yml` (`DEVELOPMENT_TEAM: "…"`) for both targets via the shared `settings.base`, then run `xcodegen generate`.

## Only Personal Team visible

**Hard fact:** Network Extension / Packet Tunnel requires a **paid Apple Developer Program** membership on the team you sign with. A free **Personal Team** cannot provision `packet-tunnel-provider` correctly.

If Xcode → Settings → Accounts shows an org team (e.g. Admin under a named team) but Signing & Capabilities → Team only lists **Personal Team**, the org is almost never “missing from the UI by accident” — Xcode’s provisioning cache only exposes teams that can create certificates/profiles.

### Most likely causes (check in order)

1. **Individual Program membership** — Account Holder invited you in App Store Connect as Admin, but Individual enrollment does **not** add users to the Apple Developer Program for signing. Only Organization enrollment can. Fix: convert membership to Organization ([Apple: switch Individual → Organization](https://developer.apple.com/support/switch-account-type/)), or have the Account Holder sign locally.
2. **No “Access to Certificates, Identifiers & Profiles”** — App Store Connect → Users and Access → your user → enable that checkbox (Organization teams only). Without it, the team appears in Accounts but not in the signing picker.
3. **Expired / unpaid Program membership** — renew on developer.apple.com; accept pending agreements.
4. **No Apple Development certificate for that team** — see clicks below.
5. **Wrong CLI tools** (CLI builds only) — `xcode-select -p` should be `/Applications/Xcode.app/Contents/Developer`, not Command Line Tools:
   `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`

### Exact clicks to refresh signing

1. Confirm portal access: [developer.apple.com/account](https://developer.apple.com/account) → team switcher (top right) shows the org → open **Certificates, Identifiers & Profiles**. If you cannot open Certificates, stop and fix (1)–(3) above.
2. Xcode → **Settings** → **Accounts** → select your Apple ID → select the org team → **Manage Certificates…** → **+** → **Apple Development** (creates cert in login keychain for that team). Do not revoke other people’s certificates.
3. Still on Accounts: select the account → **Download Manual Profiles** (if shown) / wait for sync.
4. Sign out of the Apple ID in Accounts (−), quit Xcode, reopen, add the Apple ID again (+).
5. Open `Scepter.xcodeproj` → target **Scepter** and **PacketTunnel** → Signing & Capabilities → Team → select the org (not Personal Team).
6. On the portal, create/enable App IDs `com.time2map.vpn` and `com.time2map.vpn.tunnel` with **Network Extensions** (Packet Tunnel) + App Group `group.com.time2map.vpn` (macOS).

### Local sanity checks (Terminal)

```bash
# Must show Apple Development identities after Manage Certificates
security find-identity -v -p codesigning

# Prefer full Xcode, not Command Line Tools
xcode-select -p
# → /Applications/Xcode.app/Contents/Developer

# After Team is selectable, regenerate if you set DEVELOPMENT_TEAM in project.yml
cd apps/macos-tunnel && xcodegen generate
```

If `security find-identity -v -p codesigning` prints `0 valid identities found`, Xcode has never successfully created a signing cert for a Program team on this Mac — the Team picker will stay stuck on Personal Team until portal access + Manage Certificates succeed.

## Qt integration point

This host app is a thin Swift shell with Start/Stop VPN buttons calling `ScepterTunnelHost`.

Production UI lives in `apps/desktop` (Qt6). Wire Start VPN via:

- `apps/desktop/src/macos/ScepterNEBridge.mm` — ObjC++ wrapper around `NETunnelProviderManager` / `ScepterTunnelHost`
- Or embed Qt frameworks into this `.app` later and keep NE host code here

## Hard blocker

Without an Apple Developer Program team + Network Extension entitlement on **both** App IDs + the shared App Group, the appex will not provision or run.
