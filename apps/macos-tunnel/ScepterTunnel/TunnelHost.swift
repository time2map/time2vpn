import Foundation
import NetworkExtension
import os.log

private let log = Logger(subsystem: "com.time2map.vpn", category: "TunnelHost")

/// Thin host API the Qt / ObjC++ side will call.
/// Installs / enables the Packet Tunnel VPN configuration via NETunnelProviderManager.
@objc public enum TunnelHostErrorCode: Int {
  case notConfigured = 1
  case startFailed = 2
}

@objc(ScepterTunnelHost)
public final class TunnelHost: NSObject {
  @objc public static let tunnelBundleID = "com.time2map.vpn.tunnel"
  @objc public static let appGroupID = "group.com.time2map.vpn"

  @objc public static func loadOrCreateManager(completion: @escaping (NETunnelProviderManager?, Error?) -> Void) {
    NETunnelProviderManager.loadAllFromPreferences { managers, error in
      if let error {
        completion(nil, error)
        return
      }
      if let existing = managers?.first {
        completion(existing, nil)
        return
      }
      let manager = NETunnelProviderManager()
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = tunnelBundleID
      proto.serverAddress = "Time2VPN"
      proto.providerConfiguration = [:]
      manager.protocolConfiguration = proto
      manager.localizedDescription = "Time2VPN"
      manager.isEnabled = true
      manager.saveToPreferences { saveError in
        if let saveError {
          completion(nil, saveError)
          return
        }
        manager.loadFromPreferences { loadError in
          completion(loadError == nil ? manager : nil, loadError)
        }
      }
    }
  }

  @objc public static func startVPN(completion: @escaping (Error?) -> Void) {
    loadOrCreateManager { manager, error in
      guard let manager else {
        completion(error)
        return
      }
      do {
        // Pass optional start options (e.g. ConfigJSON) later from Qt.
        try manager.connection.startVPNTunnel()
        log.info("startVPNTunnel requested")
        completion(nil)
      } catch {
        completion(error)
      }
    }
  }

  @objc public static func stopVPN(completion: @escaping (Error?) -> Void) {
    loadOrCreateManager { manager, error in
      guard let manager else {
        completion(error)
        return
      }
      manager.connection.stopVPNTunnel()
      log.info("stopVPNTunnel requested")
      completion(nil)
    }
  }

  @objc public static func statusDescription() -> String {
    // Best-effort sync probe; prefer observing NEVPNStatusDidChange in production UI.
    return "use NETunnelProviderManager.connection.status"
  }
}
