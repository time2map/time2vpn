import Foundation

/// Append-only tunnel log in the App Group — readable by host UI and appex.
enum SharedTunnelLog {
  static let appGroupID = "group.com.time2map.vpn"
  static let filename = "tunnel.log"
  private static let maxBytes: UInt64 = 512 * 1024
  private static let lock = NSLock()

  static func logURL() -> URL {
    containerURL().appendingPathComponent(filename)
  }

  static func containerURL() -> URL {
    if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
      return url
    }
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSTemporaryDirectory())
    let dir = base.appendingPathComponent("Time2VPN", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  static func append(_ line: String) {
    lock.lock()
    defer { lock.unlock() }

    let stamp = timeFormatter.string(from: Date())
    let text = "[\(stamp)] \(line)\n"
    guard let data = text.data(using: .utf8) else { return }

    let url = logURL()
    if !FileManager.default.fileExists(atPath: url.path) {
      FileManager.default.createFile(atPath: url.path, contents: nil)
    }
    rotateIfNeeded(url: url)
    guard let handle = try? FileHandle(forWritingTo: url) else { return }
    defer { try? handle.close() }
    handle.seekToEndOfFile()
    handle.write(data)
  }

  /// Returns newly appended lines since `offset` (UTF-8 byte offset in the log file).
  /// If the file was truncated (size < offset), resets offset to 0 and reads from the start.
  static func readTail(since offset: inout UInt64) -> String {
    let url = logURL()
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? UInt64 else {
      return ""
    }
    // Host may have an stale offset from a previous session after appex truncate.
    if size < offset {
      offset = 0
    }
    guard size > offset else {
      return ""
    }
    guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
    defer { try? handle.close() }
    handle.seek(toFileOffset: offset)
    let data = handle.readDataToEndOfFile()
    offset = size
    return String(data: data, encoding: .utf8) ?? ""
  }

  /// Truncate the shared log. Returns the post-truncate size (normally 0).
  @discardableResult
  static func clear() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    try? Data().write(to: logURL(), options: .atomic)
    return (try? FileManager.default.attributesOfItem(atPath: logURL().path)[.size] as? UInt64) ?? 0
  }

  private static func rotateIfNeeded(url: URL) {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? UInt64,
          size > maxBytes else {
      return
    }
    guard let data = try? Data(contentsOf: url) else { return }
    let keep = data.suffix(Int(maxBytes / 2))
    try? keep.write(to: url, options: .atomic)
  }

  private static let timeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
  }()
}
