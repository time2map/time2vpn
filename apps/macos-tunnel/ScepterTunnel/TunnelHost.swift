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
        // Конфигурация могла быть создана раньше — без киллсвитча и с on-demand.
        // Доводим её до нужного состояния, иначе includeAllNetworks не действует
        // и трафик уходит мимо туннеля (наблюдали именно это).
        healExisting(existing) { m in
          completion(m, nil)
        }
        return
      }
      let manager = NETunnelProviderManager()
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = tunnelBundleID
      proto.serverAddress = "Time2VPN"
      proto.providerConfiguration = [:]
      // Киллсвитч: весь трафик только в туннель (подробности — в applyKillSwitch).
      Self.applyKillSwitch(to: proto)

      manager.protocolConfiguration = proto
      manager.localizedDescription = "Time2VPN"
      manager.isEnabled = true
      // isOnDemandEnabled остаётся выключенным — см. комментарий выше.
      manager.isOnDemandEnabled = false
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


  /// Приводит уже существующую VPN-конфигурацию к текущим требованиям:
  /// киллсвитч включён, on-demand выключен.
  private static func healExisting(
    _ manager: NETunnelProviderManager,
    completion: @escaping (NETunnelProviderManager?) -> Void
  ) {
    guard let proto = manager.protocolConfiguration as? NETunnelProviderProtocol else {
      completion(manager)
      return
    }
    let needsKillSwitch = !proto.includeAllNetworks
    let needsOnDemandOff = manager.isOnDemandEnabled
    guard needsKillSwitch || needsOnDemandOff else {
      completion(manager)
      return
    }
    log.info("healing VPN config: killSwitch=\(needsKillSwitch, privacy: .public) onDemandOff=\(needsOnDemandOff, privacy: .public)")
    applyKillSwitch(to: proto)
    manager.protocolConfiguration = proto
    manager.isOnDemandEnabled = false
    manager.onDemandRules = []
    manager.isEnabled = true
    manager.saveToPreferences { error in
      if let error {
        log.error("heal failed: \(error.localizedDescription, privacy: .public)")
        completion(manager)
        return
      }
      manager.loadFromPreferences { _ in completion(manager) }
    }
  }

  /// Доводит существующую конфигурацию до режима «всегда через туннель».
  /// Нужно, потому что конфигурация могла быть сохранена раньше без on-demand
  /// и без includeAllNetworks.
  @objc public static func enableOnDemand(
    _ manager: NETunnelProviderManager,
    completion: @escaping (NETunnelProviderManager?, Error?) -> Void
  ) {
    let proto = manager.protocolConfiguration as? NETunnelProviderProtocol
    let alreadyStrict = proto?.includeAllNetworks == true
    guard !manager.isOnDemandEnabled
      || manager.onDemandRules?.isEmpty != false
      || manager.isEnabled == false
      || !alreadyStrict
    else {
      completion(manager, nil)
      return
    }
    manager.isEnabled = true
    manager.isOnDemandEnabled = true
    manager.onDemandRules = [NEOnDemandRuleConnect()]
    if let proto {
      applyKillSwitch(to: proto)
      manager.protocolConfiguration = proto
    }
    manager.saveToPreferences { error in
      if let error {
        completion(nil, error)
        return
      }
      manager.loadFromPreferences { loadError in
        completion(loadError == nil ? manager : nil, loadError)
      }
    }
  }

  /// Включён ли киллсвитч в сохранённой конфигурации — для индикатора на Home.
  @objc public static func isKillSwitchEnabled(completion: @escaping (Bool) -> Void) {
    NETunnelProviderManager.loadAllFromPreferences { managers, _ in
      let proto = managers?.first?.protocolConfiguration as? NETunnelProviderProtocol
      let enabled = proto?.includeAllNetworks == true
      DispatchQueue.main.async { completion(enabled) }
    }
  }

  /// КИЛЛСВИТЧ на macOS — это флаги протокола (NEVPNProtocol), а не настройки
  /// туннеля: в NEPacketTunnelNetworkSettings их нет, там они только для iOS.
  ///   includeAllNetworks  — весь трафик обязан идти в туннель;
  ///   excludeLocalNetworks — локальную сеть тоже внутрь (печать/SMB перестанут
  ///                          работать напрямую, зато нет обходного пути);
  ///   excludeAPNs / excludeDeviceCommunication — пуши Apple и Xcode не ломаем.
  @objc public static func applyKillSwitch(to proto: NEVPNProtocol) {
    proto.includeAllNetworks = true
    // true — локальные сети (и страницы авторизации в отельных Wi-Fi) идут мимо
    // туннеля. Утечки это не создаёт: Anthropic не живёт в приватных подсетях.
    proto.excludeLocalNetworks = true
    if #available(macOS 13.3, *) {
      proto.excludeAPNs = true
    }
    if #available(macOS 14.4, *) {
      proto.excludeDeviceCommunication = true
    }
  }

  /// Start VPN. When `configJSON` is provided it is written to the App Group and
  /// also passed via start options for the provider to prefer.
  ///
  /// Перед стартом туннеля системное расширение нужно активировать — иначе
  /// `startVPNTunnel` вернёт «extension not installed». Активация идемпотентна:
  /// если расширение уже стоит, система ответит сразу.
  @objc public static func startVPN(configJSON: String?, completion: @escaping (Error?) -> Void) {
    if let configJSON, !configJSON.isEmpty {
      do {
        try SingBoxConfigBuilder.writeActiveConfig(configJSON)
      } catch {
        completion(error)
        return
      }
    }

    SystemExtensionActivator.shared.activate(extensionID: tunnelBundleID) { activationError in
      if let activationError {
        // Стартовать туннель без установленного расширения нельзя: macOS будет
        // пытаться запустить провайдер, тот не найдётся, и on-demand устроит
        // бесконечный цикл connect/disconnect. Поэтому — честная ошибка наверх.
        log.error("system extension activation: \(activationError.localizedDescription, privacy: .public)")
        completion(activationError)
        return
      }
      startManagerAndTunnel(configJSON: configJSON, completion: completion)
    }
  }

  private static func startManagerAndTunnel(configJSON: String?, completion: @escaping (Error?) -> Void) {
    loadOrCreateManager { manager, error in
      guard let manager else {
        completion(error)
        return
      }
      do {
        var options: [String: NSObject]?
        if let configJSON, !configJSON.isEmpty {
          options = ["ConfigJSON": configJSON as NSString]
        }
        try manager.connection.startVPNTunnel(options: options)
        log.info("startVPNTunnel requested (config_bytes=\(configJSON?.utf8.count ?? 0, privacy: .public))")
        completion(nil)
      } catch {
        completion(error)
      }
    }
  }

  /// Convenience for call sites that already wrote `active-config.json`.
  @objc public static func startVPN(completion: @escaping (Error?) -> Void) {
    startVPN(configJSON: nil, completion: completion)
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
