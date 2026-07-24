import Foundation
import Network
import NetworkExtension
import SystemConfiguration

struct DiagnosticsSnapshot: Equatable {
  var capturedAt: Date
  var vpnStatus: String
  var vpnConnected: Bool
  var selectedProfile: String
  var dnsServers: [String]
  var publicIP: String
  var publicIPSource: String
  var reachability: [ReachabilityRow]
  var latencyURLMs: Int?
  var notes: [String]

  struct ReachabilityRow: Equatable {
    var target: String
    var ok: Bool
    var detail: String
  }

  var plainText: String {
    var lines: [String] = []
    let stamp = ISO8601DateFormatter().string(from: capturedAt)
    lines.append("Time2VPN Diagnostics — \(stamp)")
    lines.append("VPN: \(vpnStatus)\(vpnConnected ? " (connected)" : "")")
    lines.append("Profile: \(selectedProfile)")
    lines.append("DNS: \(dnsServers.isEmpty ? "—" : dnsServers.joined(separator: ", "))")
    lines.append("Public IP: \(publicIP)\(publicIPSource.isEmpty ? "" : " via \(publicIPSource)")")
    if let latencyURLMs {
      lines.append("URL latency (\(TestDefaults.latencyURL)): \(LatencyDisplay.text(latencyURLMs))")
    }
    lines.append("Reachability:")
    for row in reachability {
      lines.append("  \(row.ok ? "OK" : "FAIL")  \(row.target) — \(row.detail)")
    }
    if !notes.isEmpty {
      lines.append("Notes:")
      for n in notes { lines.append("  - \(n)") }
    }
    return lines.joined(separator: "\n")
  }
}

enum DiagnosticsCollector {
  static func collect(
    vpnStatus: NEVPNStatus,
    selectedProfileName: String?
  ) async -> DiagnosticsSnapshot {
    let dns = dnsServers()
    let (ip, source) = await fetchPublicIP()
    let reach = await probeReachability()
    let urlMs = await LatencyTester.httpURLMs()

    var notes: [String] = []
    if dns.isEmpty {
      notes.append("Could not read DNS servers from system config / resolv.conf")
    }
    if ip == "—" {
      notes.append("Public IP lookup failed on all endpoints")
    }

    return DiagnosticsSnapshot(
      capturedAt: Date(),
      vpnStatus: describe(vpnStatus),
      vpnConnected: vpnStatus == .connected,
      selectedProfile: selectedProfileName ?? "—",
      dnsServers: dns,
      publicIP: ip,
      publicIPSource: source,
      reachability: reach,
      latencyURLMs: urlMs,
      notes: notes
    )
  }

  static func describe(_ status: NEVPNStatus) -> String {
    switch status {
    case .invalid: return "invalid"
    case .disconnected: return "disconnected"
    case .connecting: return "connecting"
    case .connected: return "connected"
    case .reasserting: return "reasserting"
    case .disconnecting: return "disconnecting"
    @unknown default: return "unknown"
    }
  }

  // MARK: - DNS

  static func dnsServers() -> [String] {
    var servers: [String] = []
    if let dynamic = dynamicStoreDNS() {
      servers.append(contentsOf: dynamic)
    }
    if servers.isEmpty {
      servers.append(contentsOf: resolvConfDNS())
    }
    // Deduplicate preserving order.
    var seen = Set<String>()
    return servers.filter { seen.insert($0).inserted }
  }

  private static func dynamicStoreDNS() -> [String]? {
    guard let store = SCDynamicStoreCreate(nil, "Time2VPNDiagnostics" as CFString, nil, nil) else {
      return nil
    }
    let key = "State:/Network/Global/DNS" as CFString
    guard let value = SCDynamicStoreCopyValue(store, key) as? [String: Any],
          let list = value["ServerAddresses"] as? [String] else {
      return nil
    }
    return list
  }

  private static func resolvConfDNS() -> [String] {
    guard let text = try? String(contentsOfFile: "/etc/resolv.conf", encoding: .utf8) else {
      return []
    }
    return text
      .split(whereSeparator: \.isNewline)
      .compactMap { line -> String? in
        let parts = line.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2, parts[0] == "nameserver" else { return nil }
        return String(parts[1])
      }
  }

  // MARK: - Public IP

  static func fetchPublicIP() async -> (String, String) {
    for endpoint in TestDefaults.ipCheckURLs {
      guard let url = URL(string: endpoint) else { continue }
      var request = URLRequest(url: url)
      request.timeoutInterval = 4
      request.cachePolicy = .reloadIgnoringLocalCacheData
      do {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
          continue
        }
        if let ip = parseIP(from: data) {
          let host = url.host ?? endpoint
          return (ip, host)
        }
      } catch {
        continue
      }
    }
    return ("—", "")
  }

  private static func parseIP(from data: Data) -> String? {
    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      for key in ["ip", "query", "origin"] {
        if let s = obj[key] as? String, looksLikeIP(s) { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
      }
    }
    let text = String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if looksLikeIP(text) { return text }
    return nil
  }

  private static func looksLikeIP(_ s: String) -> Bool {
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.contains(":") { return trimmed.split(separator: ":").count >= 3 } // rough IPv6
    let parts = trimmed.split(separator: ".")
    guard parts.count == 4 else { return false }
    return parts.allSatisfy { UInt8($0) != nil }
  }

  // MARK: - Reachability

  private static let reachTargets: [(String, Int)] = [
    ("1.1.1.1", 443),
    ("8.8.8.8", 53),
    ("cp.cloudflare.com", 80),
  ]

  static func probeReachability() async -> [DiagnosticsSnapshot.ReachabilityRow] {
    var rows: [DiagnosticsSnapshot.ReachabilityRow] = []
    for (host, port) in reachTargets {
      let ms = await LatencyTester.tcpConnectMs(host: host, port: port, timeoutMs: 2_500)
      if ms > 0 {
        rows.append(.init(target: "\(host):\(port)", ok: true, detail: "\(ms) ms"))
      } else {
        rows.append(.init(target: "\(host):\(port)", ok: false, detail: "unreachable"))
      }
    }
    return rows
  }
}
