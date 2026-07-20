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

  override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
    let configJSON = loadConfigJSON(options: options)
    log.info("startTunnel config_bytes=\(configJSON.utf8.count, privacy: .public)")

    let settings = Self.makeNetworkSettings()
    setTunnelNetworkSettings(settings) { [weak self] error in
      guard let self else {
        completionHandler(error)
        return
      }
      if let error {
        log.error("setTunnelNetworkSettings failed: \(error.localizedDescription, privacy: .public)")
        completionHandler(error)
        return
      }

      var errBuf = [CChar](repeating: 0, count: 512)
      let rc = configJSON.withCString { cstr -> Int32 in
        scepter_core_start(UnsafeMutablePointer(mutating: cstr), &errBuf, Int32(errBuf.count))
      }
      if rc != 0 {
        let msg = String(cString: errBuf)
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
      log.info("core started: \(version, privacy: .public)")

      ScepterCoreBridge.shared.attach(provider: self)
      scepter_core_set_output_callback(ScepterCoreBridge.outputTrampoline, Unmanaged.passUnretained(ScepterCoreBridge.shared).toOpaque())

      self.pumpRunning = true
      self.startPacketPump()
      completionHandler(nil)
    }
  }

  override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
    log.info("stopTunnel reason=\(String(describing: reason), privacy: .public)")
    pumpRunning = false
    scepter_core_set_output_callback(nil, nil)
    ScepterCoreBridge.shared.detach()
    scepter_core_stop()
    completionHandler()
  }

  // MARK: - Network settings (minimal smoke)

  static func makeNetworkSettings() -> NEPacketTunnelNetworkSettings {
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")

    let ipv4 = NEIPv4Settings(addresses: ["10.255.0.1"], subnetMasks: ["255.255.255.0"])
    // Default route through tunnel for smoke; tighten later (split / include lists).
    ipv4.includedRoutes = [NEIPv4Route.default()]
    settings.ipv4Settings = ipv4

    let ipv6 = NEIPv6Settings(addresses: ["fd00::1"], networkPrefixLengths: [NSNumber(value: 64)])
    ipv6.includedRoutes = [NEIPv6Route.default()]
    settings.ipv6Settings = ipv6

    settings.dnsSettings = NEDNSSettings(servers: ["1.1.1.1", "8.8.8.8"])
    settings.mtu = 1500
    return settings
  }

  // MARK: - Config

  private func loadConfigJSON(options: [String: NSObject]?) -> String {
    if let raw = options?["ConfigJSON"] as? String, !raw.isEmpty {
      return raw
    }
    if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
      let path = url.appendingPathComponent("active-config.json")
      if let data = try? Data(contentsOf: path), let s = String(data: data, encoding: .utf8), !s.isEmpty {
        return s
      }
    }
    // Minimal stub config so core start succeeds without App Group content yet.
    return #"{"log":{"level":"info"},"inbounds":[],"outbounds":[{"type":"direct","tag":"direct"}]}"#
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
