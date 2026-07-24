import Foundation

enum SpeedTestPhase: Equatable {
  case download
  case upload
}

struct SpeedTestResult: Equatable {
  var mbps: Double
  var bytes: Int64
  var elapsedSeconds: Double
  var cancelled: Bool
  var errorDescription: String?

  var displayMbps: String {
    if cancelled { return "cancelled" }
    if let errorDescription { return "fail (\(errorDescription))" }
    return String(format: "%.1f Mbps", mbps)
  }

  /// Value persisted on a profile: positive Mbps, `-1` on failure, `nil` when cancelled.
  var persistedMbps: Double? {
    if cancelled { return nil }
    if errorDescription != nil { return -1 }
    return mbps
  }

  static let skippedCancelled = SpeedTestResult(
    mbps: 0,
    bytes: 0,
    elapsedSeconds: 0,
    cancelled: true,
    errorDescription: nil
  )
}

/// Download + upload pair for one profile speed test.
struct BidirectionalSpeedTestResult: Equatable {
  var download: SpeedTestResult
  var upload: SpeedTestResult

  var cancelled: Bool {
    download.cancelled || upload.cancelled
  }

  var displayLine: String {
    let down = Self.legDisplay(download, arrow: "↓")
    let up = Self.legDisplay(upload, arrow: "↑")
    if download.cancelled && upload.bytes == 0 && upload.mbps == 0 {
      return "cancelled"
    }
    if download.cancelled {
      return "cancelled"
    }
    return "\(down) \(up) Mbps"
  }

  private static func legDisplay(_ result: SpeedTestResult, arrow: String) -> String {
    if result.cancelled { return "\(arrow)cancelled" }
    if result.errorDescription != nil {
      return "\(arrow)fail"
    }
    return String(format: "%@%.1f", arrow, result.mbps)
  }
}

/// Cancelable timed HTTPS speed test (Throne `SIMPLEDL` + Cloudflare upload).
///
/// Download: large GET, stop after `durationMs` of payload.
/// Upload: POST body to Cloudflare `__up`, stop after `durationMs` of send progress.
final class SpeedTester: NSObject, URLSessionDataDelegate {
  private var session: URLSession?
  private var task: URLSessionTask?
  private var bytesTransferred: Int64 = 0
  private var startedAt: Date?
  private var firstByteAt: Date?
  private var continuation: CheckedContinuation<SpeedTestResult, Never>?
  private var onProgress: ((Double, Int64) -> Void)?
  private var didFinish = false
  private var durationMs = 0
  private var uploadTempURL: URL?
  private let lock = NSLock()

  var isRunning: Bool {
    lock.lock()
    defer { lock.unlock() }
    return continuation != nil
  }

  func cancel() {
    task?.cancel()
  }

  /// Timed download (default: CacheFly 100 MB sample).
  func run(
    urlString: String = TestDefaults.speedURL,
    timeoutMs: Int = TestDefaults.speedTimeoutMs,
    durationMs: Int = TestDefaults.speedDurationMs,
    onProgress: ((Double, Int64) -> Void)? = nil
  ) async -> SpeedTestResult {
    await runDownload(
      urlString: urlString,
      timeoutMs: timeoutMs,
      durationMs: durationMs,
      onProgress: onProgress
    )
  }

  func runDownload(
    urlString: String = TestDefaults.speedURL,
    timeoutMs: Int = TestDefaults.speedTimeoutMs,
    durationMs: Int = TestDefaults.speedDurationMs,
    onProgress: ((Double, Int64) -> Void)? = nil
  ) async -> SpeedTestResult {
    guard let url = URL(string: urlString) else {
      return SpeedTestResult(mbps: 0, bytes: 0, elapsedSeconds: 0, cancelled: false, errorDescription: "bad URL")
    }

    cancel()
    await waitUntilIdle()
    prepareRun(durationMs: durationMs, onProgress: onProgress)

    let session = makeSession(timeoutMs: timeoutMs, durationMs: self.durationMs)
    self.session = session

    return await withCheckedContinuation { continuation in
      self.continuation = continuation
      var request = URLRequest(url: url)
      request.httpMethod = "GET"
      let task = session.dataTask(with: request)
      self.task = task
      task.resume()
    }
  }

  /// Timed upload via Cloudflare Speed Test (`POST https://speed.cloudflare.com/__up`).
  func runUpload(
    urlString: String = TestDefaults.speedUploadURL,
    timeoutMs: Int = TestDefaults.speedTimeoutMs,
    durationMs: Int = TestDefaults.speedDurationMs,
    bodyBytes: Int = TestDefaults.speedUploadBodyBytes,
    onProgress: ((Double, Int64) -> Void)? = nil
  ) async -> SpeedTestResult {
    guard let url = URL(string: urlString) else {
      return SpeedTestResult(mbps: 0, bytes: 0, elapsedSeconds: 0, cancelled: false, errorDescription: "bad URL")
    }

    cancel()
    await waitUntilIdle()

    let tempURL: URL
    do {
      tempURL = try Self.makeZeroFilledFile(byteCount: max(1_048_576, bodyBytes))
    } catch {
      return SpeedTestResult(
        mbps: 0,
        bytes: 0,
        elapsedSeconds: 0,
        cancelled: false,
        errorDescription: error.localizedDescription
      )
    }

    prepareRun(durationMs: durationMs, onProgress: onProgress)
    uploadTempURL = tempURL

    let session = makeSession(timeoutMs: timeoutMs, durationMs: self.durationMs)
    self.session = session

    return await withCheckedContinuation { continuation in
      self.continuation = continuation
      var request = URLRequest(url: url)
      request.httpMethod = "POST"
      request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
      let task = session.uploadTask(with: request, fromFile: tempURL)
      self.task = task
      task.resume()
    }
  }

  /// Download then upload; stops early if cancelled between phases.
  func runBidirectional(
    onProgress: ((_ phase: SpeedTestPhase, _ mbps: Double, _ bytes: Int64) -> Void)? = nil
  ) async -> BidirectionalSpeedTestResult {
    let download = await runDownload(onProgress: { mbps, bytes in
      onProgress?(.download, mbps, bytes)
    })
    if download.cancelled {
      return BidirectionalSpeedTestResult(download: download, upload: .skippedCancelled)
    }

    let upload = await runUpload(onProgress: { mbps, bytes in
      onProgress?(.upload, mbps, bytes)
    })
    return BidirectionalSpeedTestResult(download: download, upload: upload)
  }

  private func prepareRun(durationMs: Int, onProgress: ((Double, Int64) -> Void)?) {
    self.onProgress = onProgress
    self.durationMs = max(0, durationMs)
    bytesTransferred = 0
    startedAt = Date()
    firstByteAt = nil
    didFinish = false
    uploadTempURL = nil
  }

  private func makeSession(timeoutMs: Int, durationMs: Int) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    let requestTimeout = max(1, TimeInterval(timeoutMs) / 1_000)
    let resourceTimeout = max(
      requestTimeout,
      TimeInterval(timeoutMs) / 1_000,
      TimeInterval(durationMs) / 1_000 + 5
    )
    config.timeoutIntervalForRequest = requestTimeout
    config.timeoutIntervalForResource = resourceTimeout
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    return URLSession(configuration: config, delegate: self, delegateQueue: nil)
  }

  private func waitUntilIdle() async {
    for _ in 0 ..< 50 {
      if !isRunning { return }
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
  }

  private func finish(_ result: SpeedTestResult) {
    lock.lock()
    guard !didFinish else {
      lock.unlock()
      return
    }
    didFinish = true
    let cont = continuation
    continuation = nil
    let temp = uploadTempURL
    uploadTempURL = nil
    lock.unlock()

    session?.invalidateAndCancel()
    session = nil
    task = nil
    onProgress = nil
    if let temp {
      try? FileManager.default.removeItem(at: temp)
    }
    cont?.resume(returning: result)
  }

  private func currentMbps() -> Double {
    guard let firstByteAt else { return 0 }
    let elapsed = Date().timeIntervalSince(firstByteAt)
    guard elapsed > 0.05 else { return 0 }
    return (Double(bytesTransferred) * 8.0) / elapsed / 1_000_000.0
  }

  private func measuredElapsed() -> Double {
    if let firstByteAt {
      return max(0.001, Date().timeIntervalSince(firstByteAt))
    }
    if let startedAt {
      return max(0.001, Date().timeIntervalSince(startedAt))
    }
    return 0.001
  }

  private func finishMeasured(cancelled: Bool, errorDescription: String?) {
    let bytes = bytesTransferred
    let elapsed = measuredElapsed()
    let mbps = (Double(bytes) * 8.0) / elapsed / 1_000_000.0
    finish(SpeedTestResult(
      mbps: (cancelled || errorDescription != nil) && bytes == 0 ? 0 : mbps,
      bytes: bytes,
      elapsedSeconds: elapsed,
      cancelled: cancelled,
      errorDescription: errorDescription
    ))
  }

  /// Stop after the configured window and keep the measured rate.
  private func finishIfDurationElapsed() {
    guard durationMs > 0, firstByteAt != nil else { return }
    let elapsedMs = measuredElapsed() * 1_000
    guard elapsedMs >= Double(durationMs) else { return }
    finishMeasured(cancelled: false, errorDescription: bytesTransferred == 0 ? "empty transfer" : nil)
    task?.cancel()
  }

  private func noteProgress(additionalBytes: Int64 = 0, absoluteBytes: Int64? = nil) {
    if let absoluteBytes {
      bytesTransferred = absoluteBytes
    } else if additionalBytes > 0 {
      bytesTransferred += additionalBytes
    }
    if firstByteAt == nil, bytesTransferred > 0 {
      firstByteAt = Date()
    }
    let mbps = currentMbps()
    onProgress?(mbps, bytesTransferred)
    finishIfDurationElapsed()
  }

  private static func makeZeroFilledFile(byteCount: Int) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("scepter-speed-up-\(UUID().uuidString).bin")
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    let chunk = Data(count: 1_048_576)
    var remaining = byteCount
    while remaining > 0 {
      let n = min(remaining, chunk.count)
      if n == chunk.count {
        try handle.write(contentsOf: chunk)
      } else {
        try handle.write(contentsOf: chunk.prefix(n))
      }
      remaining -= n
    }
    return url
  }

  // MARK: - URLSessionDataDelegate / TaskDelegate

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    noteProgress(additionalBytes: Int64(data.count))
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didSendBodyData bytesSent: Int64,
    totalBytesSent: Int64,
    totalBytesExpectedToSend: Int64
  ) {
    noteProgress(absoluteBytes: totalBytesSent)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    lock.lock()
    let alreadyFinished = didFinish
    lock.unlock()
    if alreadyFinished { return }

    if let error {
      let ns = error as NSError
      let cancelled = ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
      if cancelled {
        finishMeasured(cancelled: true, errorDescription: nil)
      } else {
        finishMeasured(cancelled: false, errorDescription: error.localizedDescription)
      }
      return
    }

    finishMeasured(cancelled: false, errorDescription: bytesTransferred == 0 ? "empty transfer" : nil)
  }
}
