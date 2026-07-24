import Foundation

/// Share-link / URI parsers (Throne/NekoBox-style schemes).
enum ShareLinkParser {
  struct ParseError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
  }

  /// Parse one or more lines; returns profiles ready to insert (id=0).
  static func parse(_ input: String, defaultGroupID: Int) throws -> [VPNProfile] {
    let lines = input
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && !$0.hasPrefix("#") }

    guard !lines.isEmpty else {
      throw ParseError(message: "Clipboard / input is empty")
    }

    var profiles: [VPNProfile] = []
    for line in lines {
      if let p = try parseOne(line, gid: defaultGroupID) {
        profiles.append(p)
      }
    }
    if profiles.isEmpty {
      throw ParseError(message: "No supported share links found (ss/vmess/vless/trojan/socks/http/hy2)")
    }
    return profiles
  }

  static func parseOne(_ link: String, gid: Int) throws -> VPNProfile? {
    let lower = link.lowercased()
    if lower.hasPrefix("ss://") {
      return try parseShadowsocks(link, gid: gid)
    }
    if lower.hasPrefix("vmess://") {
      return try parseVMess(link, gid: gid)
    }
    if lower.hasPrefix("vless://") {
      return try parseVLESS(link, gid: gid)
    }
    if lower.hasPrefix("trojan://") {
      return try parseTrojan(link, gid: gid)
    }
    if lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://") {
      return try parseHysteria2(link, gid: gid)
    }
    if lower.hasPrefix("socks://") || lower.hasPrefix("socks5://") || lower.hasPrefix("socks4://") {
      return try parseSocks(link, gid: gid)
    }
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
      // Only treat as HTTP proxy share-link if it looks like user@host (not a random webpage URL).
      if link.contains("@") {
        return try parseHTTP(link, gid: gid)
      }
      return nil
    }
    return nil
  }

  // MARK: - Protocols

  private static func parseShadowsocks(_ link: String, gid: Int) throws -> VPNProfile {
    var outbound = OutboundConfig.blank(.shadowsocks)
    let (beforeHash, fragment) = splitFragment(link)

    let body = String(beforeHash.dropFirst("ss://".count))
    let url: URL
    if body.contains("@") {
      guard let u = URL(string: beforeHash) else {
        throw ParseError(message: "Invalid ss:// URL")
      }
      url = u
    } else {
      // v2rayN: base64(method:password@host:port)#name
      let b64 = body.components(separatedBy: "#").first ?? body
      guard let decoded = decodeBase64(b64) else {
        throw ParseError(message: "Invalid ss:// base64 payload")
      }
      guard let u = URL(string: "ss://\(decoded)") ?? URL(string: "https://\(decoded)") else {
        throw ParseError(message: "Invalid ss:// decoded payload")
      }
      url = u
    }

    outbound.server = url.host ?? ""
    outbound.serverPort = url.port ?? 8388
    if let password = url.password, !password.isEmpty {
      outbound.method = url.user ?? "aes-128-gcm"
      outbound.password = password
    } else if let user = url.user, let decoded = decodeBase64(user) {
      let parts = decoded.split(separator: ":", maxSplits: 1).map(String.init)
      guard parts.count == 2 else { throw ParseError(message: "Invalid ss method:password") }
      outbound.method = parts[0]
      outbound.password = parts[1]
    } else {
      throw ParseError(message: "ss:// missing credentials")
    }

    if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
      applyQuery(items, to: &outbound)
    }

    return makeProfile(name: fragment.isEmpty ? "SS \(outbound.server)" : fragment, type: .shadowsocks, outbound: outbound, gid: gid)
  }

  private static func parseVMess(_ link: String, gid: Int) throws -> VPNProfile {
    var outbound = OutboundConfig.blank(.vmess)
    let payload = String(link.dropFirst("vmess://".count))
    if let jsonText = decodeBase64(payload),
       let data = jsonText.data(using: .utf8),
       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      outbound.uuid = stringValue(obj["id"])
      outbound.server = stringValue(obj["add"])
      outbound.serverPort = intValue(obj["port"]) ?? 443
      outbound.alterId = intValue(obj["aid"]) ?? 0
      outbound.security = stringValue(obj["scy"], fallback: "auto")
      var net = stringValue(obj["net"])
      if net == "h2" { net = "http" }
      outbound.transport = net
      outbound.host = stringValue(obj["host"])
      outbound.path = stringValue(obj["path"])
      if stringValue(obj["tls"]) == "tls" {
        outbound.tlsEnabled = true
        outbound.sni = stringValue(obj["sni"])
      }
      let name = stringValue(obj["ps"], fallback: "VMess \(outbound.server)")
      return makeProfile(name: name, type: .vmess, outbound: outbound, gid: gid)
    }

    guard let url = URL(string: link) else { throw ParseError(message: "Invalid vmess:// URL") }
    let (name, _) = nameAndQuery(url)
    outbound.server = url.host ?? ""
    outbound.serverPort = url.port ?? 443
    outbound.uuid = url.user ?? ""
    if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
      applyQuery(items, to: &outbound)
      if let enc = items.first(where: { $0.name == "encryption" })?.value { outbound.security = enc }
      if let aid = items.first(where: { $0.name == "alterId" })?.value, let v = Int(aid) { outbound.alterId = v }
    }
    return makeProfile(name: name.isEmpty ? "VMess \(outbound.server)" : name, type: .vmess, outbound: outbound, gid: gid)
  }

  private static func parseVLESS(_ link: String, gid: Int) throws -> VPNProfile {
    guard let url = URL(string: link) else { throw ParseError(message: "Invalid vless:// URL") }
    var outbound = OutboundConfig.blank(.vless)
    let (name, items) = nameAndQuery(url)
    outbound.server = url.host ?? ""
    outbound.serverPort = url.port ?? 443
    outbound.uuid = url.user ?? ""
    applyQuery(items, to: &outbound)
    if let flow = items.first(where: { $0.name.lowercased() == "flow" })?.value {
      outbound.flow = flow
    }
    // REALITY / TLS share links always need the TLS block; plain `security=none` stays off.
    if outbound.usesReality
      || !outbound.sni.isEmpty
      || items.contains(where: {
        $0.name.lowercased() == "security" && ($0.value == "tls" || $0.value == "reality")
      })
    {
      outbound.tlsEnabled = true
    }
    return makeProfile(name: name.isEmpty ? "VLESS \(outbound.server)" : name, type: .vless, outbound: outbound, gid: gid)
  }

  private static func parseTrojan(_ link: String, gid: Int) throws -> VPNProfile {
    guard let url = URL(string: link) else { throw ParseError(message: "Invalid trojan:// URL") }
    var outbound = OutboundConfig.blank(.trojan)
    let (name, items) = nameAndQuery(url)
    outbound.server = url.host ?? ""
    outbound.serverPort = url.port ?? 443
    outbound.password = url.user ?? ""
    outbound.tlsEnabled = true
    applyQuery(items, to: &outbound)
    return makeProfile(name: name.isEmpty ? "Trojan \(outbound.server)" : name, type: .trojan, outbound: outbound, gid: gid)
  }

  private static func parseHysteria2(_ link: String, gid: Int) throws -> VPNProfile {
    guard let url = URL(string: link) else { throw ParseError(message: "Invalid hy2:// URL") }
    var outbound = OutboundConfig.blank(.hysteria2)
    let (name, items) = nameAndQuery(url)
    outbound.server = url.host ?? ""
    outbound.serverPort = url.port ?? 443
    outbound.password = url.user ?? ""
    if let pass = url.password, !pass.isEmpty {
      outbound.password = pass
      outbound.username = url.user ?? ""
    }
    outbound.tlsEnabled = true
    applyQuery(items, to: &outbound)
    if let sni = items.first(where: { $0.name == "sni" })?.value { outbound.sni = sni }
    if let insecure = items.first(where: { $0.name == "insecure" })?.value {
      outbound.insecure = insecure == "1" || insecure == "true"
    }
    return makeProfile(name: name.isEmpty ? "Hysteria2 \(outbound.server)" : name, type: .hysteria2, outbound: outbound, gid: gid)
  }

  private static func parseSocks(_ link: String, gid: Int) throws -> VPNProfile {
    guard let url = URL(string: link) else { throw ParseError(message: "Invalid socks:// URL") }
    var outbound = OutboundConfig.blank(.socks)
    let (name, _) = nameAndQuery(url)
    outbound.server = url.host ?? ""
    outbound.serverPort = url.port ?? 1080
    outbound.username = url.user ?? ""
    outbound.password = url.password ?? ""
    return makeProfile(name: name.isEmpty ? "SOCKS \(outbound.server)" : name, type: .socks, outbound: outbound, gid: gid)
  }

  private static func parseHTTP(_ link: String, gid: Int) throws -> VPNProfile {
    guard let url = URL(string: link) else { throw ParseError(message: "Invalid http:// URL") }
    var outbound = OutboundConfig.blank(.http)
    let (name, _) = nameAndQuery(url)
    outbound.server = url.host ?? ""
    outbound.serverPort = url.port ?? (url.scheme == "https" ? 443 : 80)
    outbound.username = url.user ?? ""
    outbound.password = url.password ?? ""
    return makeProfile(name: name.isEmpty ? "HTTP \(outbound.server)" : name, type: .http, outbound: outbound, gid: gid)
  }

  // MARK: - Helpers

  private static func makeProfile(name: String, type: ProxyType, outbound: OutboundConfig, gid: Int) -> VPNProfile {
    var o = outbound
    o.type = type
    return VPNProfile(
      id: 0,
      gid: gid,
      name: name,
      type: type,
      outbound: o,
      latencyMs: nil,
      speedMbps: nil,
      speedUploadMbps: nil,
      traffic: "—",
      routeProfileID: nil
    )
  }

  private static func splitFragment(_ link: String) -> (String, String) {
    guard let idx = link.firstIndex(of: "#") else { return (link, "") }
    let before = String(link[..<idx])
    let frag = String(link[link.index(after: idx)...]).removingPercentEncoding ?? String(link[link.index(after: idx)...])
    return (before, frag)
  }

  private static func nameAndQuery(_ url: URL) -> (String, [URLQueryItem]) {
    let name = url.fragment?.removingPercentEncoding ?? ""
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return (name, items)
  }

  private static func applyQuery(_ items: [URLQueryItem], to outbound: inout OutboundConfig) {
    for item in items {
      let key = item.name.lowercased()
      let value = item.value ?? ""
      switch key {
      case "sni", "peer":
        outbound.sni = value
        if !value.isEmpty { outbound.tlsEnabled = true }
      case "security":
        outbound.security = value.isEmpty ? outbound.security : value
        if value == "tls" || value == "reality" { outbound.tlsEnabled = true }
        if value == "none" { outbound.tlsEnabled = false }
      case "type", "network":
        outbound.transport = value == "h2" ? "http" : value
      case "host":
        outbound.host = value
      case "path":
        outbound.path = value
      case "allowinsecure", "insecure":
        outbound.insecure = value == "1" || value.lowercased() == "true"
      case "pbk", "publickey", "public_key":
        // v2rayN / Throne REALITY public key.
        outbound.realityPublicKey = value
        if !value.isEmpty {
          outbound.tlsEnabled = true
          if outbound.security == "auto" { outbound.security = "reality" }
        }
      case "sid", "shortid", "short_id":
        outbound.realityShortId = value
      case "fp", "fingerprint":
        outbound.fingerprint = value
      case "alpn":
        outbound.alpn = value
      case "flow":
        outbound.flow = value
      default:
        break
      }
    }
  }

  private static func decodeBase64(_ raw: String) -> String? {
    var s = raw
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let pad = (4 - s.count % 4) % 4
    if pad > 0 { s += String(repeating: "=", count: pad) }
    guard let data = Data(base64Encoded: s) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private static func stringValue(_ any: Any?, fallback: String = "") -> String {
    if let s = any as? String { return s }
    if let n = any as? NSNumber { return n.stringValue }
    return fallback
  }

  private static func intValue(_ any: Any?) -> Int? {
    if let i = any as? Int { return i }
    if let n = any as? NSNumber { return n.intValue }
    if let s = any as? String { return Int(s) }
    return nil
  }
}

