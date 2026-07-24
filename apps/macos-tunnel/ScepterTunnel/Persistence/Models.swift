import Foundation

/// Proxy outbound types supported in the Swift host (Throne subset).
enum ProxyType: String, CaseIterable, Codable, Equatable {
  case shadowsocks
  case vmess
  case vless
  case trojan
  case socks
  case http
  case hysteria2

  var displayName: String {
    switch self {
    case .shadowsocks: return "Shadowsocks"
    case .vmess: return "VMess"
    case .vless: return "VLESS"
    case .trojan: return "Trojan"
    case .socks: return "SOCKS"
    case .http: return "HTTP"
    case .hysteria2: return "Hysteria2"
    }
  }

  var shortName: String {
    switch self {
    case .shadowsocks: return "SS"
    case .vmess: return "VMess"
    case .vless: return "VLESS"
    case .trojan: return "Trojan"
    case .socks: return "SOCKS"
    case .http: return "HTTP"
    case .hysteria2: return "Hysteria2"
    }
  }
}

/// Sentinel outbound IDs used by route rules (mirrors Throne `outboundID` enum).
/// Positive IDs refer to saved VPN profile rows (`profiles.id`) as additional outbounds.
enum OutboundSentinel: Int, CaseIterable {
  case proxy = -1
  case direct = -2
  case block = -3

  var tag: String {
    switch self {
    case .proxy: return "proxy"
    case .direct: return "direct"
    case .block: return "block"
    }
  }

  var displayName: String {
    switch self {
    case .proxy: return "Proxy (primary)"
    case .direct: return "Direct"
    case .block: return "Block"
    }
  }
}

/// Resolves route rule / default outbound IDs to sing-box tags and UI labels.
enum OutboundRef {
  /// Primary connected profile uses tag `proxy`; other profiles use `proxy-<id>`.
  static func tag(for outboundID: Int, primaryProfileID: Int) -> String {
    if let sentinel = OutboundSentinel(rawValue: outboundID) {
      return sentinel.tag
    }
    if outboundID == primaryProfileID {
      return OutboundSentinel.proxy.tag
    }
    return "proxy-\(outboundID)"
  }

  static func displayName(for outboundID: Int, profiles: [VPNProfile]) -> String {
    if let sentinel = OutboundSentinel(rawValue: outboundID) {
      return sentinel.displayName
    }
    if let profile = profiles.first(where: { $0.id == outboundID }) {
      return profile.name
    }
    return "profile#\(outboundID)"
  }

  /// Profile IDs referenced by a route (default + rules), excluding sentinels.
  static func referencedProfileIDs(in route: RouteProfile?) -> Set<Int> {
    guard let route else { return [] }
    var ids = Set<Int>()
    if route.defaultOutboundID > 0 {
      ids.insert(route.defaultOutboundID)
    }
    for rule in route.rules where rule.outboundID > 0 {
      ids.insert(rule.outboundID)
    }
    return ids
  }
}

/// Throne-like outbound fields stored as JSON in `profiles.outbound_json`.
struct OutboundConfig: Codable, Equatable {
  var type: ProxyType
  var server: String
  var serverPort: Int
  var password: String
  var method: String
  var uuid: String
  var alterId: Int
  var security: String
  var flow: String
  var username: String
  var tlsEnabled: Bool
  var sni: String
  var insecure: Bool
  var transport: String
  var host: String
  var path: String
  var upMbps: Int
  var downMbps: Int
  /// REALITY X25519 public key (`pbk` in share links → sing-box `tls.reality.public_key`).
  var realityPublicKey: String
  /// REALITY short id (`sid` → `tls.reality.short_id`).
  var realityShortId: String
  /// uTLS fingerprint (`fp` → `tls.utls.fingerprint`), e.g. `chrome`.
  var fingerprint: String
  /// Optional ALPN list as comma-separated values (`h2,http/1.1`).
  var alpn: String

  var usesReality: Bool {
    !realityPublicKey.isEmpty || security.lowercased() == "reality"
  }

  static func blank(_ type: ProxyType = .vless) -> OutboundConfig {
    OutboundConfig(
      type: type,
      server: "",
      serverPort: type == .shadowsocks ? 8388 : 443,
      password: "",
      method: "aes-128-gcm",
      uuid: "",
      alterId: 0,
      security: "auto",
      flow: "",
      username: "",
      tlsEnabled: type == .trojan || type == .vless || type == .hysteria2,
      sni: "",
      insecure: false,
      transport: "",
      host: "",
      path: "",
      upMbps: 100,
      downMbps: 100,
      realityPublicKey: "",
      realityShortId: "",
      fingerprint: "",
      alpn: ""
    )
  }

  var addressDisplay: String {
    guard !server.isEmpty else { return "—" }
    return "\(server):\(serverPort)"
  }

  /// Backward-compatible decode: older `outbound_json` rows omit Reality/uTLS keys.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    type = try c.decode(ProxyType.self, forKey: .type)
    server = try c.decodeIfPresent(String.self, forKey: .server) ?? ""
    serverPort = try c.decodeIfPresent(Int.self, forKey: .serverPort) ?? 443
    password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
    method = try c.decodeIfPresent(String.self, forKey: .method) ?? "aes-128-gcm"
    uuid = try c.decodeIfPresent(String.self, forKey: .uuid) ?? ""
    alterId = try c.decodeIfPresent(Int.self, forKey: .alterId) ?? 0
    security = try c.decodeIfPresent(String.self, forKey: .security) ?? "auto"
    flow = try c.decodeIfPresent(String.self, forKey: .flow) ?? ""
    username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
    tlsEnabled = try c.decodeIfPresent(Bool.self, forKey: .tlsEnabled) ?? false
    sni = try c.decodeIfPresent(String.self, forKey: .sni) ?? ""
    insecure = try c.decodeIfPresent(Bool.self, forKey: .insecure) ?? false
    transport = try c.decodeIfPresent(String.self, forKey: .transport) ?? ""
    host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
    path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
    upMbps = try c.decodeIfPresent(Int.self, forKey: .upMbps) ?? 100
    downMbps = try c.decodeIfPresent(Int.self, forKey: .downMbps) ?? 100
    realityPublicKey = try c.decodeIfPresent(String.self, forKey: .realityPublicKey) ?? ""
    realityShortId = try c.decodeIfPresent(String.self, forKey: .realityShortId) ?? ""
    fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint) ?? ""
    alpn = try c.decodeIfPresent(String.self, forKey: .alpn) ?? ""
  }

  init(
    type: ProxyType,
    server: String,
    serverPort: Int,
    password: String,
    method: String,
    uuid: String,
    alterId: Int,
    security: String,
    flow: String,
    username: String,
    tlsEnabled: Bool,
    sni: String,
    insecure: Bool,
    transport: String,
    host: String,
    path: String,
    upMbps: Int,
    downMbps: Int,
    realityPublicKey: String = "",
    realityShortId: String = "",
    fingerprint: String = "",
    alpn: String = ""
  ) {
    self.type = type
    self.server = server
    self.serverPort = serverPort
    self.password = password
    self.method = method
    self.uuid = uuid
    self.alterId = alterId
    self.security = security
    self.flow = flow
    self.username = username
    self.tlsEnabled = tlsEnabled
    self.sni = sni
    self.insecure = insecure
    self.transport = transport
    self.host = host
    self.path = path
    self.upMbps = upMbps
    self.downMbps = downMbps
    self.realityPublicKey = realityPublicKey
    self.realityShortId = realityShortId
    self.fingerprint = fingerprint
    self.alpn = alpn
  }
}

struct VPNGroup: Identifiable, Equatable {
  let id: Int
  var name: String
  var url: String
  var profileIDs: [Int]
  var displayOrder: Int
}

struct VPNProfile: Identifiable, Equatable {
  let id: Int
  var gid: Int
  var name: String
  var type: ProxyType
  var outbound: OutboundConfig
  var latencyMs: Int?
  /// Last download speed test (Mbps). `<0` fail, `nil` never tested / cleared.
  var speedMbps: Double?
  /// Last upload speed test (Mbps). `<0` fail, `nil` never tested / cleared.
  var speedUploadMbps: Double?
  var traffic: String
  /// Bound route profile; `nil` → use app default (`settings.current_route_id`).
  var routeProfileID: Int?

  var address: String { outbound.addressDisplay }
  var typeLabel: String { type.shortName }
}

struct RouteRule: Identifiable, Equatable {
  var id: Int { order }
  var order: Int
  var name: String
  var domain: [String]
  var domainSuffix: [String]
  var domainKeyword: [String]
  var ipCIDR: [String]
  var processName: [String]
  /// Absolute executable paths (sing-box `process_path` on Darwin).
  var processPath: [String]
  /// sing-box `rule_set` tags (must match enabled `RemoteRuleSet.tag` entries).
  var ruleSet: [String]
  /// `OutboundSentinel` raw value, or a positive `profiles.id` for multi-outbound.
  var outboundID: Int
  var invert: Bool

  static let appRulePrefix = "[app] "

  var isAppRule: Bool { name.hasPrefix(Self.appRulePrefix) }

  static func blank(order: Int) -> RouteRule {
    RouteRule(
      order: order,
      name: "Rule \(order + 1)",
      domain: [],
      domainSuffix: [],
      domainKeyword: [],
      ipCIDR: [],
      processName: [],
      processPath: [],
      ruleSet: [],
      outboundID: OutboundSentinel.proxy.rawValue,
      invert: false
    )
  }

  static func appRule(appName: String, processName: String, processPath: String?, outboundID: Int, order: Int) -> RouteRule {
    RouteRule(
      order: order,
      name: appRulePrefix + appName,
      domain: [],
      domainSuffix: [],
      domainKeyword: [],
      ipCIDR: [],
      processName: processName.isEmpty ? [] : [processName],
      processPath: processPath.map { [$0] } ?? [],
      ruleSet: [],
      outboundID: outboundID,
      invert: false
    )
  }
}

/// Remote sing-box rule-set (Throne `type: remote` / local cache after host download).
struct RemoteRuleSet: Identifiable, Equatable {
  let id: Int
  var tag: String
  var url: String
  /// sing-box format: `binary` (.srs) or `source`.
  var format: String
  var enabled: Bool
  /// Filename under `AppPaths.ruleSetsDirectory()` (e.g. `geosite-cn.srs`).
  var localFilename: String
  var lastDownloadedAt: Int?
  var lastError: String
  var displayOrder: Int

  var isDownloaded: Bool {
    guard !localFilename.isEmpty else { return false }
    return FileManager.default.fileExists(atPath: localFileURL().path)
  }

  func localFileURL() -> URL {
    let name = localFilename.isEmpty ? "\(sanitizedTag).srs" : localFilename
    return AppPaths.ruleSetsDirectory().appendingPathComponent(name)
  }

  var sanitizedTag: String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
    let cleaned = tag.unicodeScalars.map { allowed.contains($0) ? Character($0) : Character("-") }
    let s = String(cleaned)
    return s.isEmpty ? "rule-set-\(id)" : s
  }

  var statusLabel: String {
    if !lastError.isEmpty { return "error" }
    if isDownloaded {
      if let ts = lastDownloadedAt {
        let d = Date(timeIntervalSince1970: TimeInterval(ts))
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return "ok \(f.string(from: d))"
      }
      return "ok"
    }
    return enabled ? "not downloaded" : "off"
  }
}

struct RouteProfile: Identifiable, Equatable {
  let id: Int
  var name: String
  var defaultOutboundID: Int
  var rules: [RouteRule]
}

struct AppSettings: Equatable {
  var currentGroupID: Int
  var currentProfileID: Int?
  var currentRouteID: Int
}
