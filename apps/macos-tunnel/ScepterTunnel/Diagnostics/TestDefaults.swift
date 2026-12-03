import AppKit
import Foundation

/// Throne-aligned defaults for host-side tests (`SettingsRepo` in Throne).
enum TestDefaults {
  /// Throne `test_latency_url`.
  static let latencyURLKey = "test_latency_url"
  /// Throne `simple_dl_url`.
  static let speedURLKey = "simple_dl_url"
  static let speedUploadURLKey = "simple_ul_url"
  static let latencyTimeoutKey = "url_test_timeout_ms"
  static let speedTimeoutKey = "speed_test_timeout_ms"
  static let speedDurationKey = "speed_test_duration_ms"

  static let defaultLatencyURL = "https://cp.cloudflare.com/"
  /// Large HTTPS sample so timed downloads can run several seconds (ATS-safe).
  static let defaultSpeedURL = "https://cachefly.cachefly.net/100mb.test"
  /// Cloudflare Speed Test upload API (`@cloudflare/speedtest` / speed.cloudflare.com).
  /// POST `application/octet-stream` body; no API key. Verified HTTPS 200.
  static let defaultSpeedUploadURL = "https://speed.cloudflare.com/__up"
  /// Throne `url_test_timeout_ms`.
  static let defaultLatencyTimeoutMs = 3_000
  /// Per-phase URLSession resource budget (slow start + timed window).
  static let defaultSpeedTimeoutMs = 20_000
  /// How long to transfer after first byte before stopping and reporting Mbps (each direction).
  static let defaultSpeedDurationMs = 8_000
  /// Upload body size (bytes). ~100 MB matches CacheFly download sample; timed cancel stops early on fast links.
  static let speedUploadBodyBytes = 100 * 1_048_576

  /// Public IP endpoints (Throne uses `api.ip2location.io`; extras as fallbacks).
  static let ipCheckURLs = [
    "https://api.ip2location.io/",
    "https://api.ipify.org?format=json",
    "https://icanhazip.com",
  ]

  static var speedURL: String {
    get {
      let stored = UserDefaults.standard.string(forKey: speedURLKey) ?? defaultSpeedURL
      // Migrate cleartext / tiny defaults that finish too quickly or fail ATS.
      if stored.hasPrefix("http://") || stored.contains("1mb.test") {
        return defaultSpeedURL
      }
      return stored
    }
    set { UserDefaults.standard.set(newValue, forKey: speedURLKey) }
  }

  static var speedUploadURL: String {
    get {
      let stored = UserDefaults.standard.string(forKey: speedUploadURLKey) ?? defaultSpeedUploadURL
      if stored.hasPrefix("http://") {
        return defaultSpeedUploadURL
      }
      return stored
    }
    set { UserDefaults.standard.set(newValue, forKey: speedUploadURLKey) }
  }

  static var latencyURL: String {
    get {
      let stored = UserDefaults.standard.string(forKey: latencyURLKey) ?? defaultLatencyURL
      if stored.hasPrefix("http://") {
        return defaultLatencyURL
      }
      return stored
    }
    set { UserDefaults.standard.set(newValue, forKey: latencyURLKey) }
  }

  static var latencyTimeoutMs: Int {
    get {
      let v = UserDefaults.standard.integer(forKey: latencyTimeoutKey)
      return v > 0 ? v : defaultLatencyTimeoutMs
    }
    set { UserDefaults.standard.set(newValue, forKey: latencyTimeoutKey) }
  }

  static var speedTimeoutMs: Int {
    get {
      let v = UserDefaults.standard.integer(forKey: speedTimeoutKey)
      // Bump legacy 5s defaults so multi-second timed downloads can finish.
      if v > 0 && v < defaultSpeedTimeoutMs { return defaultSpeedTimeoutMs }
      return v > 0 ? v : defaultSpeedTimeoutMs
    }
    set { UserDefaults.standard.set(newValue, forKey: speedTimeoutKey) }
  }

  static var speedDurationMs: Int {
    get {
      let v = UserDefaults.standard.integer(forKey: speedDurationKey)
      return v > 0 ? v : defaultSpeedDurationMs
    }
    set { UserDefaults.standard.set(newValue, forKey: speedDurationKey) }
  }
}

/// Latency display helpers matching Throne `Profile::DisplayLatencyColor`.
enum LatencyDisplay {
  /// Throne: `<0` fail, `0` cleared/cancelled, `>0` measured ms.
  static func text(_ ms: Int?) -> String {
    guard let ms else { return "—" }
    // Неудачный замер показываем как «—», а не «fail»: это состояние данных,
    // а не ошибка программы (в карточке рядом ещё и скорость).
    if ms < 0 { return "—" }
    if ms == 0 { return "—" }
    return "\(ms) ms"
  }

  static func color(_ ms: Int?) -> NSColor {
    guard let ms else { return HomeTheme.secondaryText }
    if ms < 0 { return NSColor.systemGray }
    if ms == 0 { return HomeTheme.secondaryText }
    if ms <= 100 { return NSColor.systemGreen }
    if ms <= 300 { return NSColor.systemYellow }
    return NSColor.systemRed
  }
}

/// Bidirectional speed display for profile cards / home (`↓12.4 ↑3.1 Mbps`).
enum SpeedDisplay {
  /// `<0` fail, `0` cleared, `>0` measured Mbps, `nil` never tested.
  static func text(download: Double?, upload: Double?) -> String {
    let down = legText(download, arrow: "↓")
    let up = legText(upload, arrow: "↑")
    // Единицу показываем только рядом с числом: «↓— ↑— Mbps» читалось как ошибка.
    let hasNumber = (download ?? 0) > 0 || (upload ?? 0) > 0
    switch (down, up) {
    case (nil, nil):
      return "—"
    case let (d?, u?):
      return hasNumber ? "\(d) \(u) Mbps" : "\(d) \(u)"
    case let (d?, nil):
      return hasNumber ? "\(d) Mbps" : d
    case let (nil, u?):
      return hasNumber ? "\(u) Mbps" : u
    }
  }

  /// Legacy single-value formatter (download-only).
  static func text(_ mbps: Double?) -> String {
    text(download: mbps, upload: nil)
  }

  static func color(download: Double?, upload: Double?) -> NSColor {
    let primary = download ?? upload
    guard let mbps = primary else { return HomeTheme.secondaryText }
    if mbps < 0 { return NSColor.systemGray }
    if mbps == 0 { return HomeTheme.secondaryText }
    if mbps >= 50 { return NSColor.systemGreen }
    if mbps >= 10 { return NSColor.systemYellow }
    return NSColor.systemOrange
  }

  static func color(_ mbps: Double?) -> NSColor {
    color(download: mbps, upload: nil)
  }

  static let testingPlaceholder = "…"

  static func testingText(
    phase: SpeedTestPhase,
    liveMbps: Double,
    completedDownloadMbps: Double?
  ) -> String {
    switch phase {
    case .download:
      if liveMbps > 0 {
        return String(format: "↓%.1f…", liveMbps)
      }
      return "↓…"
    case .upload:
      let down: String
      if let completedDownloadMbps, completedDownloadMbps > 0 {
        down = String(format: "↓%.1f", completedDownloadMbps)
      } else if let completedDownloadMbps, completedDownloadMbps < 0 {
        down = "↓—"
      } else {
        down = "↓—"
      }
      if liveMbps > 0 {
        return String(format: "%@ ↑%.1f…", down, liveMbps)
      }
      return "\(down) ↑…"
    }
  }

  private static func legText(_ mbps: Double?, arrow: String) -> String? {
    guard let mbps else { return nil }
    if mbps < 0 { return "\(arrow)—" }
    if mbps == 0 { return nil }
    return String(format: "%@%.1f", arrow, mbps)
  }
}
