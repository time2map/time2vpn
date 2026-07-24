# Scepter SQLite schema (portable)

GUI-owned database for profiles / groups / routes / rule-sets / settings. The Packet Tunnel extension does **not** read this DB; the host writes a generated `active-config.json` snapshot into the App Group before `startVPNTunnel`.

**Location (macOS):** App Group `group.com.time2map.vpn` → `scepter.sqlite` (falls back to `~/Library/Application Support/Time2VPN/` if the group container is unavailable).

Throne-inspired concepts; field names are intentionally close so a Qt port can reuse the same SQL.

## Tables

### `entity_ids`
Single-row ID allocator.

| Column | Type | Notes |
|---|---|---|
| `profile_last_id` | INTEGER | |
| `group_last_id` | INTEGER | |
| `route_profile_last_id` | INTEGER | |
| `rule_set_last_id` | INTEGER | Remote `.srs` catalog |

### `groups`
| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | |
| `name` | TEXT | |
| `url` | TEXT | Subscription URL (future) |
| `info` | TEXT | |
| `profiles_json` | TEXT | Ordered member profile IDs JSON array |
| `created_at` / `updated_at` | INTEGER | Unix seconds |

### `groups_order`
| Column | Type | Notes |
|---|---|---|
| `group_id` | INTEGER PK | FK → `groups(id)` CASCADE |
| `display_order` | INTEGER | Tab order |

### `profiles`
| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | |
| `type` | TEXT | `shadowsocks` / `vmess` / `vless` / `trojan` / `socks` / `http` / `hysteria2` |
| `name` | TEXT | |
| `gid` | INTEGER | FK → `groups(id)` CASCADE |
| `latency` | INTEGER NULL | ms |
| `outbound_json` | TEXT | Codable `OutboundConfig` blob |
| `traffic_dl` / `traffic_up` | INTEGER | Reserved |
| `route_profile_id` | INTEGER NULL | FK → `route_profiles(id)`; **NULL = inherit app default** (`settings.current_route_id`) |
| `speed_mbps` | REAL NULL | Last **download** speed test (Mbps); `<0` fail; **NULL = never tested** |
| `speed_upload_mbps` | REAL NULL | Last **upload** speed test (Mbps); `<0` fail; **NULL = never tested** |
| `created_at` / `updated_at` | INTEGER | |

**Migration:** existing DBs get `route_profile_id` via `ALTER TABLE … ADD COLUMN` (NULL). Behavior unchanged until the user assigns a route in the profile editor. Deleting a route profile clears bindings that pointed at it (profiles fall back to Default). Existing DBs also get `speed_mbps` / `speed_upload_mbps` via `ALTER TABLE … ADD COLUMN` (NULL).

### `route_profiles`
| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | |
| `name` | TEXT | |
| `default_outbound_id` | INTEGER | `-1` proxy (primary Connect profile), `-2` direct, `-3` block, or positive `profiles.id` for multi-outbound |
| `created_at` / `updated_at` | INTEGER | Unix seconds |

### `route_rules`
| Column | Type | Notes |
|---|---|---|
| `route_profile_id` | INTEGER | FK CASCADE |
| `rule_order` | INTEGER | Composite PK with profile id |
| `name` | TEXT | `[auto] …` managed; `[app] …` per-app UI |
| `domain_json` / `domain_suffix_json` / `domain_keyword_json` | TEXT | JSON string arrays |
| `ip_cidr_json` / `process_name_json` / `process_path_json` | TEXT | JSON string arrays (`process_path` = Darwin absolute executable paths). Config export synthesizes `process_path_regex` over the `.app` bundle (Chromium helpers) and Safari→`com.apple.WebKit.Networking`. |
| `rule_set_json` | TEXT | JSON string array of sing-box rule-set tags |
| `invert` | INTEGER | 0/1 |
| `outbound_id` | INTEGER | Sentinel (`-1`/`-2`/`-3`) or `profiles.id` for an extra outbound |

**Migration:** existing DBs get `process_path_json` via `ALTER TABLE … ADD COLUMN` (default `[]`).

### Multi-outbound config export

When a route’s Final or any rule references a positive profile id:

- Primary Connect profile → outbound tag `proxy`
- Other referenced profiles → `proxy-<id>` (built from their `outbound_json`)
- Missing profile ids fail export with a clear error

All proxy server IP literals get a direct `/32` (or `/128`) rule so dials stay off the TUN path.
Hostname servers (typical VLESS) get a `domain`→direct rule plus `domain_resolver: dns-bootstrap` (UDP/1.1.1.1, no detour — empty `direct` detour is rejected by sing-box) so the outbound can resolve before app DNS is up. The Packet Tunnel also resolves hostname servers to A records at start and adds them to NE `excludedRoutes` (same idea as Hy2 IP literals).

**DNS:** hijacked client DNS uses `final: dns-bootstrap` (direct UDP). DoH (`dns-remote`) is kept without `detour: proxy` so a broken VLESS cannot zero `dns_out`.

**VLESS / REALITY:** `outbound_json` stores `realityPublicKey`, `realityShortId`, `fingerprint`, `alpn` (from share-link `pbk` / `sid` / `fp` / `alpn`). Config export emits `tls.reality` + `tls.utls`. Older rows without these keys still decode; **re-import the share link** if Reality fields were dropped on an earlier import.

### `rule_sets`
Remote / cached sing-box rule-sets (Throne `type: remote` catalog + host-side download).

| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | |
| `tag` | TEXT UNIQUE | sing-box `rule_set` tag (e.g. `geosite-cn`) |
| `url` | TEXT | Canonical `raw.githubusercontent.com` URL |
| `format` | TEXT | `binary` (`.srs`) or `source` |
| `enabled` | INTEGER | 0/1 — included in generated config when 1 |
| `local_filename` | TEXT | File under App Group `rule-sets/` |
| `last_downloaded_at` | INTEGER NULL | Unix seconds |
| `last_error` | TEXT | Last download error (cleared on success) |
| `display_order` | INTEGER | UI order |
| `created_at` / `updated_at` | INTEGER | |

Seeded presets (disabled until the user enables + downloads) are a curated subset of Throne’s MetaCubeX / regional catalog (~69 tags from `srslist.h` + Antizapret / Re-filter / AdBlock) — see `RuleSetDefaults`, README, and the [routeprofiles release](https://github.com/throneproj/routeprofiles/releases/tag/release). Missing presets are inserted on upgrade without overwriting user rows.

### `settings`
| Column | Type | Notes |
|---|---|---|
| `key` | TEXT PK | |
| `value` | TEXT | |

Known keys: `current_group`, `current_profile`, `current_route_id`.

## Config export

Selected **proxy profile** + **effective route** + rule-sets **referenced by that route’s rules** → sing-box JSON via `SingBoxConfigBuilder`, written to App Group `active-config.json` and passed as `startVPNTunnel` option `ConfigJSON`.

**Effective route resolution (Start):**

1. If `profiles.route_profile_id` is set and the row exists → use that route profile.
2. Else → `settings.current_route_id` (Preferences → Default route / Routing → Use as Default).

This lets one profile use “Bypass RU” while another (e.g. closed network with RU domains) binds to a “Full Proxy” route with no RU→direct auto-rules.

On enable/disable, `ProfileStore.syncAutoRouteRules(on:togglingTag:enabled:)` writes managed `[auto]` rules onto the **target route only**, using that route’s existing managed tags ± the toggled tag (not every globally enabled set). Routing UI: the route being edited; toolbar menu: the effective route for the currently selected proxy profile. On Start, `healMissingAutoRouteRulesIfNeeded(on:)` only refreshes routes that already have `[auto]` rules — it never force-wires global enables onto app Default.

Rule-set entries:

- If the `.srs` file exists under `rule-sets/` → `"type": "local", "path": "…"`.
- Otherwise → Throne-compatible `"type": "remote", "format": "binary", "url": "<jsDelivr mirror>"`.

Downloaded binaries live at App Group / Application Support → `rule-sets/<tag>.srs`.

### Managed auto rules

Rules named `[auto] …` are rewritten from enabled curated tags (`RuleSetAutoRoute`). User rules without that prefix are preserved. Example after enabling `geosite-ru` + `geoip-ru`:

```json
"route": {
  "rule_set": [
    { "type": "local", "tag": "geoip-ru", "format": "binary", "path": "…/geoip-ru.srs" },
    { "type": "local", "tag": "geosite-ru", "format": "binary", "path": "…/geosite-ru.srs" }
  ],
  "rules": [
    { "action": "sniff" },
    { "protocol": "dns", "action": "hijack-dns" },
    { "ip_cidr": ["10.0.0.0/8", "…"], "outbound": "direct" },
    { "rule_set": ["geoip-ru", "geosite-ru"], "outbound": "direct" }
  ],
  "final": "proxy"
}
```
