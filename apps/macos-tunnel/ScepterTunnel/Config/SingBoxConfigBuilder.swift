import Darwin
import Foundation

/// Builds a minimal sing-box-compatible JSON from selected profile + route profile.
enum SingBoxConfigBuilder {
  struct BuildInput {
    var profile: VPNProfile
    var route: RouteProfile?
    /// Enabled remote/local rule-sets (Throne `route.rule_set`).
    var ruleSets: [RemoteRuleSet] = []
    /// All saved profiles — used when route rules reference additional outbounds.
    var allProfiles: [Int: VPNProfile] = [:]
  }

  /// TUN address prefix used by both sing-box inbound and NE settings.
  static let tunIPv4Address = "10.255.0.1"
  static let tunIPv4Prefix = "\(tunIPv4Address)/30"

  /// DNS used to resolve outbound `server` hostnames before the proxy is up.
  /// No `detour` — sing-box rejects detour to an empty `direct` outbound; the DNS
  /// dialer already dials like empty direct (physical iface via `auto_detect_interface`).
  /// Hijacked client DNS also uses bootstrap as `final` so DoH-via-proxy cannot
  /// dead-lock when VLESS/Reality is misconfigured (`unknown version: 72`).
  private static let dnsBootstrapTag = "dns-bootstrap"
  private static let dnsRemoteTag = "dns-remote"
  private static let dnsLocalTag = "dns-local"

  static func build(_ input: BuildInput) throws -> String {
    let primary = input.profile
    let outbound = try buildOutbound(from: primary, tag: OutboundSentinel.proxy.tag)
    var outbounds: [[String: Any]] = [
      outbound,
      ["type": "direct", "tag": OutboundSentinel.direct.tag],
      ["type": "block", "tag": OutboundSentinel.block.tag],
    ]

    // Extra proxy outbounds referenced by the route (multi-profile distribution).
    let extraIDs = OutboundRef.referencedProfileIDs(in: input.route)
      .filter { $0 != primary.id }
      .sorted()
    var serverCIDRs = Set<String>()
    var serverHostnames = Set<String>()
    collectServerEndpoint(primary.outbound.server, cidrs: &serverCIDRs, hostnames: &serverHostnames)
    for id in extraIDs {
      guard let extra = input.allProfiles[id] else {
        throw ShareLinkParser.ParseError(
          message: "Route references missing profile #\(id). Re-save the route or pick another outbound."
        )
      }
      let tag = OutboundRef.tag(for: id, primaryProfileID: primary.id)
      outbounds.append(try buildOutbound(from: extra, tag: tag))
      collectServerEndpoint(extra.outbound.server, cidrs: &serverCIDRs, hostnames: &serverHostnames)
    }

    // Per-app / process rules must win over geosite/geoip so Chrome=proxy is not
    // overridden by geoip-ru→direct (and Safari=direct is evaluated early).
    var processUserRules: [[String: Any]] = []
    var otherUserRules: [[String: Any]] = []
    if let route = input.route {
      for rule in route.rules {
        let tag = OutboundRef.tag(for: rule.outboundID, primaryProfileID: primary.id)
        guard let json = ruleJSON(rule, outboundTag: tag) else { continue }
        if ruleHasProcessMatcher(rule) {
          processUserRules.append(json)
        } else {
          otherUserRules.append(json)
        }
      }
    }

    let finalTag: String
    if let route = input.route {
      finalTag = OutboundRef.tag(for: route.defaultOutboundID, primaryProfileID: primary.id)
    } else {
      finalTag = OutboundSentinel.proxy.tag
    }

    // Order: sniff → DNS hijack → private/proxy-server direct → per-app → other user → final.
    // NE points system DNS at 1.1.1.1; hijack-dns intercepts those queries into sing-box DNS
    // (with ipv4_only) so AAAA never reaches apps. Do not rely on TUN next-hop as DNS.
    var rules: [[String: Any]] = [
      ["action": "sniff"],
      ["protocol": "dns", "action": "hijack-dns"],
      // Belt-and-suspenders if sniff has not tagged the first UDP datagram yet.
      ["port": 53, "action": "hijack-dns"],
      [
        "ip_cidr": [
          "10.0.0.0/8",
          "172.16.0.0/12",
          "192.168.0.0/16",
          "127.0.0.0/8",
          "fc00::/7",
          "fe80::/10",
        ],
        "outbound": OutboundSentinel.direct.tag,
      ],
    ]
    if !serverCIDRs.isEmpty {
      rules.append(["ip_cidr": Array(serverCIDRs).sorted(), "outbound": OutboundSentinel.direct.tag])
    }
    if !serverHostnames.isEmpty {
      // Keep proxy hostname itself off the tun/proxy path (dial uses interface bind + bootstrap DNS).
      rules.append(["domain": Array(serverHostnames).sorted(), "outbound": OutboundSentinel.direct.tag])
    }
    rules.append(contentsOf: processUserRules)
    rules.append(contentsOf: otherUserRules)

    let ruleSetEntries = buildRuleSetEntries(input.ruleSets)
    var routeObj: [String: Any] = [
      "rules": rules,
      "final": finalTag,
      // Bind outbound dials to the physical interface (NEPlatformInterface monitor).
      "auto_detect_interface": true,
      // Resolve outbound server hostnames via direct UDP DNS (not proxy DoH).
      "default_domain_resolver": dnsBootstrapTag,
    ]
    if !ruleSetEntries.isEmpty {
      routeObj["rule_set"] = ruleSetEntries
    }

    var root: [String: Any] = [
      "log": ["level": "info"],
      "dns": [
        "servers": [
          // Bootstrap: resolve proxy server hostnames + hijacked app DNS without the proxy.
          // Omit detour — empty `direct` detour is rejected by sing-box ("makes no sense").
          [
            "type": "udp",
            "tag": dnsBootstrapTag,
            "server": "1.1.1.1",
          ],
          // Optional DoH (also direct — never require a healthy VLESS first).
          [
            "type": "https",
            "tag": dnsRemoteTag,
            "server": "1.1.1.1",
          ],
          ["type": "local", "tag": dnsLocalTag],
        ],
        "rules": [] as [[String: Any]],
        // Primary client DNS must work even when the proxy outbound is broken.
        "final": dnsBootstrapTag,
        // Tunnel is IPv4-only; never hand apps AAAA that cannot be routed.
        "strategy": "ipv4_only",
      ],
      "inbounds": [
        [
          "type": "tun",
          "tag": "tun-in",
          "interface_name": "scepter-tun",
          "address": [tunIPv4Prefix],
          "mtu": 1400,
          "auto_route": false,
          "strict_route": false,
          // gvisor userspace TCP/UDP — required for NEPacketTun (no kernel utun FD).
          // system/mixed stacks NAT TCP by writing SYNs back into the tun for a local
          // listener; on NE that write goes to NEPacketTunnelFlow and TCP never completes.
          "stack": "gvisor",
        ],
      ],
      "outbounds": outbounds,
      "route": routeObj,
    ]
    // Throne enables experimental.cache_file so sing-box can cache remote rule-sets.
    let hasRemote = ruleSetEntries.contains { ($0["type"] as? String) == "remote" }
    if hasRemote {
      root["experimental"] = [
        "cache_file": [
          "enabled": true,
          "store_fakeip": true,
          "store_rdrc": true,
        ],
      ]
    }

    let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    guard let text = String(data: data, encoding: .utf8) else {
      throw ShareLinkParser.ParseError(message: "Failed to encode sing-box JSON")
    }
    return text
  }

  static func writeActiveConfig(_ json: String) throws {
    let url = AppPaths.activeConfigURL()
    try json.data(using: .utf8)?.write(to: url, options: .atomic)
  }

  // MARK: - Rule sets

  /// Prefer App Group local `.srs` after host download; otherwise Throne-style `type: remote`.
  /// Caller supplies the sets to include (typically those referenced by the active route).
  private static func buildRuleSetEntries(_ items: [RemoteRuleSet]) -> [[String: Any]] {
    items.map { item -> [String: Any] in
      let format = item.format.isEmpty ? "binary" : item.format
      let localURL = item.localFileURL()
      if FileManager.default.fileExists(atPath: localURL.path) {
        return [
          "type": "local",
          "tag": item.tag,
          "format": format,
          "path": localURL.path,
        ]
      }
      return [
        "type": "remote",
        "tag": item.tag,
        "format": format,
        "url": RuleSetDefaults.mirroredURL(item.url),
      ]
    }
  }

  // MARK: - Helpers

  /// `/32` or `/128` CIDR for an IP literal proxy server so QUIC/TCP to it stays off the TUN path.
  static func proxyServerCIDR(_ server: String) -> String? {
    let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var sin = sockaddr_in()
    if trimmed.withCString({ inet_pton(AF_INET, $0, &sin.sin_addr) }) == 1 {
      return "\(trimmed)/32"
    }
    var sin6 = sockaddr_in6()
    if trimmed.withCString({ inet_pton(AF_INET6, $0, &sin6.sin6_addr) }) == 1 {
      return "\(trimmed)/128"
    }
    return nil
  }

  private static func collectServerEndpoint(
    _ server: String,
    cidrs: inout Set<String>,
    hostnames: inout Set<String>
  ) {
    let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if let cidr = proxyServerCIDR(trimmed) {
      cidrs.insert(cidr)
    } else {
      hostnames.insert(trimmed.lowercased())
    }
  }

  private static func isIPLiteral(_ server: String) -> Bool {
    proxyServerCIDR(server) != nil
  }

  // MARK: - Outbound

  private static func buildOutbound(from profile: VPNProfile, tag: String) throws -> [String: Any] {
    let o = profile.outbound
    var obj: [String: Any] = [
      "type": o.type.rawValue == "hysteria2" ? "hysteria2" : o.type.rawValue,
      "tag": tag,
      "server": o.server,
      "server_port": o.serverPort,
    ]

    switch o.type {
    case .shadowsocks:
      obj["method"] = o.method.isEmpty ? "aes-128-gcm" : o.method
      obj["password"] = o.password
    case .vmess:
      obj["uuid"] = o.uuid
      obj["security"] = o.security.isEmpty ? "auto" : o.security
      obj["alter_id"] = o.alterId
      applyTLSTransport(o, to: &obj)
    case .vless:
      obj["uuid"] = o.uuid
      if !o.flow.isEmpty { obj["flow"] = o.flow }
      obj["packet_encoding"] = "xudp"
      applyTLSTransport(o, to: &obj)
    case .trojan:
      obj["password"] = o.password
      applyTLSTransport(o, to: &obj)
    case .socks:
      obj["version"] = "5"
      if !o.username.isEmpty {
        obj["username"] = o.username
        obj["password"] = o.password
      }
    case .http:
      if !o.username.isEmpty {
        obj["username"] = o.username
        obj["password"] = o.password
      }
    case .hysteria2:
      obj["password"] = o.password
      obj["up_mbps"] = o.upMbps
      obj["down_mbps"] = o.downMbps
      var tls: [String: Any] = ["enabled": true]
      if !o.sni.isEmpty { tls["server_name"] = o.sni }
      if o.insecure { tls["insecure"] = true }
      obj["tls"] = tls
    }

    if o.server.isEmpty {
      throw ShareLinkParser.ParseError(message: "Profile \"\(profile.name)\" has empty server")
    }
    // Hostname servers (typical VLESS) must resolve via direct bootstrap DNS, not proxy DoH.
    if !isIPLiteral(o.server) {
      obj["domain_resolver"] = dnsBootstrapTag
    }
    return obj
  }

  private static func applyTLSTransport(_ o: OutboundConfig, to obj: inout [String: Any]) {
    let needsTLS = o.tlsEnabled || o.usesReality
    if needsTLS {
      var tls: [String: Any] = ["enabled": true]
      if !o.sni.isEmpty { tls["server_name"] = o.sni }
      if o.insecure { tls["insecure"] = true }
      let alpnParts = o.alpn
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      if !alpnParts.isEmpty {
        tls["alpn"] = alpnParts
      }
      // REALITY outbounds require uTLS; default fingerprint matches Throne/v2rayN.
      if o.usesReality || !o.fingerprint.isEmpty {
        let fp = o.fingerprint.isEmpty ? "chrome" : o.fingerprint
        tls["utls"] = [
          "enabled": true,
          "fingerprint": fp,
        ]
      }
      if !o.realityPublicKey.isEmpty {
        tls["reality"] = [
          "enabled": true,
          "public_key": o.realityPublicKey,
          "short_id": o.realityShortId,
        ]
      }
      obj["tls"] = tls
    }
    if !o.transport.isEmpty && o.transport != "tcp" {
      var transport: [String: Any] = ["type": o.transport]
      if !o.host.isEmpty { transport["headers"] = ["Host": o.host] }
      if !o.path.isEmpty { transport["path"] = o.path }
      if o.transport == "ws" || o.transport == "httpupgrade" {
        if !o.host.isEmpty { transport["headers"] = ["Host": o.host] }
      }
      if o.transport == "http" && !o.host.isEmpty {
        transport["host"] = [o.host]
      }
      if o.transport == "grpc" && !o.path.isEmpty {
        // v2rayN uses `path` as gRPC service name; sing-box expects `service_name`.
        transport["service_name"] = o.path
        transport.removeValue(forKey: "path")
      }
      obj["transport"] = transport
    }
  }

  // MARK: - Rules

  private static func ruleHasProcessMatcher(_ rule: RouteRule) -> Bool {
    !rule.processName.isEmpty || !rule.processPath.isEmpty
  }

  private static func ruleJSON(_ rule: RouteRule, outboundTag: String) -> [String: Any]? {
    var obj: [String: Any] = [
      "outbound": outboundTag,
    ]
    if !rule.domain.isEmpty { obj["domain"] = rule.domain }
    if !rule.domainSuffix.isEmpty { obj["domain_suffix"] = rule.domainSuffix }
    if !rule.domainKeyword.isEmpty { obj["domain_keyword"] = rule.domainKeyword }
    if !rule.ipCIDR.isEmpty { obj["ip_cidr"] = rule.ipCIDR }
    if !rule.ruleSet.isEmpty { obj["rule_set"] = rule.ruleSet }
    if rule.invert { obj["invert"] = true }

    applyProcessMatchers(rule, to: &obj)

    let hasMatcher = obj.keys.contains { $0 != "outbound" && $0 != "invert" }
    return hasMatcher ? obj : nil
  }

  /// Emit process matchers that cover Chromium helpers and Safari→WebKit.Networking.
  ///
  /// Live tunnel logs show Chrome traffic from `Google Chrome Helper` under the `.app`
  /// bundle (not the main binary), and Safari browsing via `com.apple.WebKit.Networking`.
  /// Exact `process_path` to the main executable therefore never matches — use
  /// `process_path_regex` over the app bundle (OR WebKit XPC) instead.
  ///
  /// Note: fields in one rule are AND; values in one array are OR. When regex is used,
  /// do not also require exact `process_name` / `process_path`.
  private static func applyProcessMatchers(_ rule: RouteRule, to obj: inout [String: Any]) {
    guard ruleHasProcessMatcher(rule) else { return }

    var pathRegex: [String] = []
    var seenRegex = Set<String>()
    let addRegex: (String) -> Void = { pattern in
      if seenRegex.insert(pattern).inserted {
        pathRegex.append(pattern)
      }
    }

    for path in rule.processPath {
      if let bundleRegex = appBundlePathRegex(from: path) {
        addRegex(bundleRegex)
      }
    }

    let safariLike = ruleImpliesSafari(rule)
    if safariLike {
      for pattern in safariBundlePathRegexes() {
        addRegex(pattern)
      }
      // Modern Safari (and other WKWebView apps) dial via this shared XPC.
      addRegex(#".*/com\.apple\.WebKit\.Networking$"#)
    }

    if !pathRegex.isEmpty {
      obj["process_path_regex"] = pathRegex
      return
    }

    // Name-only rules: expand known multi-process apps.
    let names = expandedProcessNames(rule.processName)
    if !names.isEmpty {
      obj["process_name"] = names
    }
    if !rule.processPath.isEmpty {
      obj["process_path"] = rule.processPath
    }
  }

  private static func ruleImpliesSafari(_ rule: RouteRule) -> Bool {
    let haystacks = [rule.name] + rule.processName + rule.processPath
    return haystacks.contains { $0.range(of: "Safari", options: .caseInsensitive) != nil }
  }

  /// `^/Applications/Google Chrome\.app(/|$)` from a main-binary or helper path.
  private static func appBundlePathRegex(from executablePath: String) -> String? {
    let path = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !path.isEmpty else { return nil }
    guard let range = path.range(of: ".app/", options: .caseInsensitive)
            ?? path.range(of: ".app", options: [.backwards, .caseInsensitive])
    else {
      return nil
    }
    // Include ".app" in the prefix; drop trailing path inside the bundle.
    let end = path.index(range.lowerBound, offsetBy: 4) // ".app"
    let bundlePath = String(path[..<end])
    guard bundlePath.lowercased().hasSuffix(".app") else { return nil }
    return "^\(NSRegularExpression.escapedPattern(for: bundlePath))(/|$)"
  }

  private static func safariBundlePathRegexes() -> [String] {
    let candidates = [
      "/Applications/Safari.app",
      "/System/Applications/Safari.app",
      "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app",
    ]
    return candidates.map { "^\(NSRegularExpression.escapedPattern(for: $0))(/|$)" }
  }

  private static func expandedProcessNames(_ names: [String]) -> [String] {
    var out: [String] = []
    var seen = Set<String>()
    for name in names {
      for candidate in processNameAliases(for: name) {
        if seen.insert(candidate).inserted {
          out.append(candidate)
        }
      }
    }
    return out
  }

  private static func processNameAliases(for name: String) -> [String] {
    switch name.lowercased() {
    case "google chrome", "chrome":
      return [
        "Google Chrome",
        "Google Chrome Helper",
        "Google Chrome Helper (Renderer)",
        "Google Chrome Helper (GPU)",
        "Google Chrome Helper (Plugin)",
        "Google Chrome Helper (Alerts)",
      ]
    case "safari":
      return ["Safari", "com.apple.WebKit.Networking"]
    case "chromium", "microsoft edge", "edge", "brave browser", "brave":
      // Chromium-family helpers share the same naming pattern as Chrome.
      return [name, "\(name) Helper", "\(name) Helper (Renderer)", "\(name) Helper (GPU)"]
    default:
      return [name]
    }
  }
}
