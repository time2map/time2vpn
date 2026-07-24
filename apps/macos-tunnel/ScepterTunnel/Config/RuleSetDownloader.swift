import Foundation

enum RuleSetDownloaderError: Error, LocalizedError {
  case invalidURL(String)
  case emptyResponse
  case httpStatus(Int)
  case writeFailed(String)

  var errorDescription: String? {
    switch self {
    case .invalidURL(let s): return "Invalid rule-set URL: \(s)"
    case .emptyResponse: return "Empty download response"
    case .httpStatus(let code): return "HTTP \(code) downloading rule-set"
    case .writeFailed(let s): return "Failed to write rule-set: \(s)"
    }
  }
}

/// Host-side `.srs` fetch into the App Group cache (NE-safe local paths on Start).
enum RuleSetDownloader {
  /// Download `sourceURL` to `destination`, replacing any existing file atomically.
  static func download(
    from sourceURL: URL,
    to destination: URL,
    session: URLSession = .shared
  ) async throws {
    let (tempURL, response) = try await session.download(from: sourceURL)
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      throw RuleSetDownloaderError.httpStatus(http.statusCode)
    }
    let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
    let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
    guard size > 0 else { throw RuleSetDownloaderError.emptyResponse }

    let dir = destination.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if FileManager.default.fileExists(atPath: destination.path) {
      try FileManager.default.removeItem(at: destination)
    }
    do {
      try FileManager.default.moveItem(at: tempURL, to: destination)
    } catch {
      // Cross-volume fallback
      try FileManager.default.copyItem(at: tempURL, to: destination)
      try? FileManager.default.removeItem(at: tempURL)
    }
  }

  static func download(
    urlString: String,
    to destination: URL,
    useMirror: Bool = true,
    session: URLSession = .shared
  ) async throws {
    var candidates: [String] = []
    if useMirror {
      let mirrored = RuleSetDefaults.mirroredURL(urlString)
      if mirrored != urlString {
        candidates.append(mirrored)
      }
    }
    candidates.append(urlString)

    var lastError: Error = RuleSetDownloaderError.invalidURL(urlString)
    for candidate in candidates {
      guard let url = URL(string: candidate) else {
        lastError = RuleSetDownloaderError.invalidURL(candidate)
        continue
      }
      do {
        try await download(from: url, to: destination, session: session)
        return
      } catch {
        lastError = error
      }
    }
    throw lastError
  }
}
