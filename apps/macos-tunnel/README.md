# Time2VPN macOS tunnel (Network Extension)

Xcode project (generated): containing app **Time2VPN** (target/module still `Scepter`) + Packet Tunnel appex **PacketTunnel**.

## Identifiers

Aligned with App Store Connect (`com.time2map.vpn`, SKU `vpnwithtun`, Apple ID `6792749221`).

| Item | Value |
|---|---|
| Display name | Time2VPN |
| App bundle ID | `com.time2map.vpn` |
| Tunnel appex | `com.time2map.vpn.tunnel` |
| App Group | `group.com.time2map.vpn` |
| DEVELOPMENT_TEAM | *(empty — set in Xcode; do not invent)* |

### Portal checklist (ASC alone is not enough)

Owner/admin must create these under **Certificates, Identifiers & Profiles** on [developer.apple.com](https://developer.apple.com):

1. **App ID** `com.time2map.vpn` — **Network Extensions** (Packet Tunnel) + **App Groups**
2. **App ID** `com.time2map.vpn.tunnel` — Packet Tunnel + App Groups *(conventional extension ID; ASC does not auto-create it)*
3. **App Group** `group.com.time2map.vpn` — create and assign to **both** App IDs

Without the extension App ID + shared group, Signing for the Packet Tunnel target will still fail.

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

`DEVELOPMENT_TEAM` is intentionally left empty in `project.yml` until you have a real 10-character Team ID from Membership details. Do not put a Personal Team ID here — Packet Tunnel will not provision.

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
