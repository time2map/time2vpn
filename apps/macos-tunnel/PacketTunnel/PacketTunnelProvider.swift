import Darwin
import Foundation
import NetworkExtension
import os.log

private let log = Logger(subsystem: "com.time2map.vpn.tunnel", category: "PacketTunnel")

/// Packet Tunnel Provider: owns tunnel settings, Go core lifecycle, and the
/// NEPacketTunnelFlow ↔ scepter_core packet pump.
final class PacketTunnelProvider: NEPacketTunnelProvider {
  private let appGroupID = "group.com.time2map.vpn"
  private var pumpRunning = false
  private let pumpQueue = DispatchQueue(label: "com.time2map.vpn.tunnel.pump")
  private var statsTimer: DispatchSourceTimer?

  override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
    // Fresh session log — host UI must not dump ancient history from prior runs.
    SharedTunnelLog.clear()
    let (configJSON, configSource) = loadConfigJSON(options: options)
    let neSettings = Self.makeNetworkSettings(configJSON: configJSON)
    let dnsServers = (neSettings.dnsSettings as? NEDNSSettings)?.servers ?? []
    let excluded = neSettings.ipv4Settings?.excludedRoutes?.map(\.destinationAddress) ?? []
    tunnelLog(
      "startTunnel config_bytes=\(configJSON.utf8.count) source=\(configSource) dns=\(dnsServers.joined(separator: ",")) excluded=\(excluded.joined(separator: ","))"
    )
    log.info("startTunnel config_bytes=\(configJSON.utf8.count, privacy: .public) source=\(configSource, privacy: .public)")

    setTunnelNetworkSettings(neSettings) { [weak self] error in
      guard let self else {
        completionHandler(error)
        return
      }
      if let error {
        tunnelLog("setTunnelNetworkSettings failed: \(error.localizedDescription)")
        log.error("setTunnelNetworkSettings failed: \(error.localizedDescription, privacy: .public)")
        completionHandler(error)
        return
      }

      ScepterCoreBridge.shared.attach(provider: self)

      // Route sing-box / slog lines into the same App Group tunnel.log.
      SharedTunnelLog.logURL().path.withCString { cstr in
        _ = scepter_core_set_log_path(UnsafeMutablePointer(mutating: cstr))
      }

      scepter_core_set_output_callback(ScepterCoreBridge.outputTrampoline, Unmanaged.passUnretained(ScepterCoreBridge.shared).toOpaque())

      var errBuf = [CChar](repeating: 0, count: 512)
      let rc = configJSON.withCString { cstr -> Int32 in
        scepter_core_start(UnsafeMutablePointer(mutating: cstr), &errBuf, Int32(errBuf.count))
      }
      if rc != 0 {
        let msg = String(cString: errBuf)
        tunnelLog("scepter_core_start failed (\(rc)): \(msg)")
        log.error("scepter_core_start failed (\(rc)): \(msg, privacy: .public)")
        completionHandler(
          NSError(
            domain: "com.time2map.vpn.tunnel",
            code: Int(rc),
            userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "core start failed" : msg]
          )
        )
        return
      }

      let version = String(cString: scepter_core_version())
      tunnelLog("core started: \(version)")
      if version.contains("stub") {
        tunnelLog("WARNING: stub engine — packets are echoed, not proxied. Internet will not work until sing-box is embedded.")
      }
      log.info("core started: \(version, privacy: .public)")

      self.pumpRunning = true
      self.startPacketPump()
      self.startStatsTimer()
      completionHandler(nil)
    }
  }

  override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
    tunnelLog("stopTunnel reason=\(String(describing: reason))")
    log.info("stopTunnel reason=\(String(describing: reason), privacy: .public)")
    pumpRunning = false
    statsTimer?.cancel()
    statsTimer = nil
    logPacketStats(label: "stop")
    scepter_core_set_output_callback(nil, nil)
    ScepterCoreBridge.shared.detach()
    scepter_core_stop()
    completionHandler()
  }

  // MARK: - Network settings

  /// Must stay aligned with `SingBoxConfigBuilder` tun address.
  private static let tunIPv4Address = "10.255.0.1"
  /// ULA-адрес для IPv6-ветки туннеля. Существует только чтобы завернуть
  /// IPv6 в туннель и не дать трафику уйти мимо него.
  private static let tunIPv6Address = "fdfe:dcba:9876::1"
  /// Public resolver as NE DNS target. Queries are hijacked by sing-box (`hijack-dns` +
  /// `dns.strategy=ipv4_only`). Do NOT point NE DNS at the TUN next-hop (10.255.0.2):
  /// that address is only meaningful for system-stack TCP NAT (which we do not use
  /// on NE — stack is gvisor).
  private static let systemDNSServers = ["1.1.1.1"]

  static func makeNetworkSettings(configJSON: String) -> NEPacketTunnelNetworkSettings {
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")

    // Must match sing-box tun inbound address prefix (10.255.0.1/30).
    let ipv4 = NEIPv4Settings(addresses: [tunIPv4Address], subnetMasks: ["255.255.255.252"])
    ipv4.includedRoutes = [NEIPv4Route.default()]
    // Keep proxy/server destination off the TUN — otherwise Hysteria2/QUIC loops into itself.
    ipv4.excludedRoutes = excludedIPv4Routes(from: configJSON)
    settings.ipv4Settings = ipv4

    // IPv6 НЕЛЬЗЯ оставлять незакрытым: если у сети есть IPv6, приложение уйдёт
    // напрямую по нему мимо туннеля. Поэтому заводим ULA-адрес и уводим весь
    // IPv6 в туннель. Ядро IPv6 не несёт — такие пакеты просто пропадут, но
    // утечки не будет (fail-closed), а Happy Eyeballs откатится на IPv4.
    let ipv6 = NEIPv6Settings(addresses: [tunIPv6Address],
                              networkPrefixLengths: [NSNumber(value: 64)])
    ipv6.includedRoutes = [NEIPv6Route.default()]
    settings.ipv6Settings = ipv6

    let dns = NEDNSSettings(servers: systemDNSServers)
    dns.matchDomains = [""] // empty string ⇒ all domains
    settings.dnsSettings = dns
    settings.mtu = 1400

    // ВАЖНО: includeAllNetworks / enforceRoutes в NEPacketTunnelNetworkSettings
    // на macOS НЕ существуют (API_UNAVAILABLE(macos)) — они только для iOS.
    // На macOS тот же эффект даёт NEVPNProtocol.includeAllNetworks, который
    // ставится в TunnelHost.swift рядом с созданием NETunnelProviderProtocol.

    return settings
  }

  /// Exclude outbound `server` destinations so the physical path can reach the proxy.
  /// IP literals become `/32` routes; hostnames are resolved (A records) at tunnel start.
  static func excludedIPv4Routes(from configJSON: String) -> [NEIPv4Route] {
    guard let data = configJSON.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let outbounds = root["outbounds"] as? [[String: Any]]
    else {
      return []
    }

    var routes: [NEIPv4Route] = []
    var seen = Set<String>()
    for outbound in outbounds {
      guard let server = outbound["server"] as? String else { continue }
      let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }

      var addr = in_addr()
      if trimmed.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 {
        appendExcludedIPv4(trimmed, seen: &seen, routes: &routes)
        continue
      }
      var addr6 = in6_addr()
      if trimmed.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
        continue // IPv6 excluded routes are not set on this IPv4-only tunnel.
      }
      // Hostname (typical VLESS): resolve before hijacked DNS takes over.
      for ip in resolveIPv4Addresses(hostname: trimmed) {
        appendExcludedIPv4(ip, seen: &seen, routes: &routes)
      }
    }
    return routes
  }

  private static func appendExcludedIPv4(_ ip: String, seen: inout Set<String>, routes: inout [NEIPv4Route]) {
    guard seen.insert(ip).inserted else { return }
    routes.append(NEIPv4Route(destinationAddress: ip, subnetMask: "255.255.255.255"))
  }

  private static func resolveIPv4Addresses(hostname: String) -> [String] {
    var hints = addrinfo(
      ai_flags: AI_ADDRCONFIG,
      ai_family: AF_INET,
      ai_socktype: SOCK_STREAM,
      ai_protocol: 0,
      ai_addrlen: 0,
      ai_canonname: nil,
      ai_addr: nil,
      ai_next: nil
    )
    var result: UnsafeMutablePointer<addrinfo>?
    let status = getaddrinfo(hostname, nil, &hints, &result)
    guard status == 0, let first = result else { return [] }
    defer { freeaddrinfo(first) }

    var ips: [String] = []
    var cursor: UnsafeMutablePointer<addrinfo>? = first
    while let info = cursor {
      if info.pointee.ai_family == AF_INET, let raw = info.pointee.ai_addr {
        var hostnameBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let nameStatus = getnameinfo(
          raw,
          socklen_t(info.pointee.ai_addrlen),
          &hostnameBuf,
          socklen_t(hostnameBuf.count),
          nil,
          0,
          NI_NUMERICHOST
        )
        if nameStatus == 0 {
          let ip = String(cString: hostnameBuf)
          if !ip.isEmpty { ips.append(ip) }
        }
      }
      cursor = info.pointee.ai_next
    }
    return ips
  }

  // MARK: - Config

  private func loadConfigJSON(options: [String: NSObject]?) -> (String, String) {
    if let raw = options?["ConfigJSON"] as? String, !raw.isEmpty {
      return (raw, "start_options")
    }
    if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
      let path = url.appendingPathComponent("active-config.json")
      if let data = try? Data(contentsOf: path), let s = String(data: data, encoding: .utf8), !s.isEmpty {
        return (s, "app_group:\(path.path)")
      }
    }
    // Minimal sing-box fallback config so core start succeeds without App Group content yet.
    return (
      #"{"log":{"level":"info"},"dns":{"servers":[{"type":"udp","tag":"dns-bootstrap","server":"1.1.1.1"},{"type":"https","tag":"dns-remote","server":"1.1.1.1"},{"type":"local","tag":"dns-local"}],"rules":[],"final":"dns-bootstrap","strategy":"ipv4_only"},"inbounds":[{"type":"tun","tag":"tun-in","interface_name":"scepter-tun","address":["10.255.0.1/30"],"mtu":1400,"auto_route":false,"strict_route":false,"stack":"gvisor"}],"outbounds":[{"type":"direct","tag":"direct"},{"type":"block","tag":"block"}],"route":{"rules":[{"action":"sniff"},{"protocol":"dns","action":"hijack-dns"},{"port":53,"action":"hijack-dns"}],"final":"direct","auto_detect_interface":true,"default_domain_resolver":"dns-bootstrap"}}"#,
      "fallback_empty"
    )
  }

  // MARK: - Packet pump

  private func startPacketPump() {
    pumpQueue.async { [weak self] in
      self?.readPacketsLoop()
    }
  }

  private func readPacketsLoop() {
    packetFlow.readPackets { [weak self] packets, protocols in
      guard let self, self.pumpRunning else { return }
      for (index, packet) in packets.enumerated() {
        let family: Int32
        if index < protocols.count {
          family = protocols[index].int32Value == AF_INET6 ? 6 : 4
        } else {
          family = 4
        }
        packet.withUnsafeBytes { raw in
          guard let base = raw.baseAddress else { return }
          _ = scepter_core_input_packet(UnsafeMutableRawPointer(mutating: base), Int32(packet.count), family)
        }
      }
      if self.pumpRunning {
        self.readPacketsLoop()
      }
    }
  }

  func writePacket(_ data: Data, protocolFamily: Int32) {
    let proto: NSNumber = protocolFamily == 6 ? NSNumber(value: AF_INET6) : NSNumber(value: AF_INET)
    packetFlow.writePackets([data], withProtocols: [proto])
  }

  // MARK: - Stats / shared log

  private func startStatsTimer() {
    let timer = DispatchSource.makeTimerSource(queue: pumpQueue)
    timer.schedule(deadline: .now() + 5, repeating: 10)
    timer.setEventHandler { [weak self] in
      self?.logPacketStats(label: "periodic")
    }
    timer.resume()
    statsTimer = timer
  }

  private func logPacketStats(label: String) {
    var packetsIn: UInt64 = 0
    var packetsOut: UInt64 = 0
    var dnsIn: UInt64 = 0
    var dnsOut: UInt64 = 0
    scepter_core_stats(&packetsIn, &packetsOut)
    scepter_core_dns_stats(&dnsIn, &dnsOut)
    tunnelLog(
      "packets \(label): in=\(packetsIn) out=\(packetsOut) dns_in=\(dnsIn) dns_out=\(dnsOut) running=\(scepter_core_is_running() != 0)"
    )
  }

  private func tunnelLog(_ line: String) {
    SharedTunnelLog.append(line)
    log.info("\(line, privacy: .public)")
  }
}

/// Holds a weak ref to the provider so the C output callback can write packets.
final class ScepterCoreBridge {
  static let shared = ScepterCoreBridge()
  private weak var provider: PacketTunnelProvider?

  func attach(provider: PacketTunnelProvider) {
    self.provider = provider
  }

  func detach() {
    provider = nil
  }

  static let outputTrampoline: scepter_output_packet_fn = { data, len, family, userdata in
    guard let data, len > 0, let userdata else { return }
    let bridge = Unmanaged<ScepterCoreBridge>.fromOpaque(userdata).takeUnretainedValue()
    let bytes = Data(bytes: data, count: Int(len))
    bridge.provider?.writePacket(bytes, protocolFamily: family)
  }
}
