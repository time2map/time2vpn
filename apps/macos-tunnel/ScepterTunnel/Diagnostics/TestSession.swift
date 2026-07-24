import Foundation

/// Serializes URL/speed tests so only one batch runs at a time (Throne `speedtestRunning` mutex).
final class TestSession {
  static let shared = TestSession()

  private let lock = NSLock()
  private var stopRequested = false
  private var running = false
  private let speedTester = SpeedTester()

  var isRunning: Bool {
    lock.lock()
    defer { lock.unlock() }
    return running
  }

  func requestStop() {
    lock.lock()
    stopRequested = true
    lock.unlock()
    speedTester.cancel()
  }

  private func begin() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !running else { return false }
    running = true
    stopRequested = false
    return true
  }

  private func end() {
    lock.lock()
    running = false
    stopRequested = false
    lock.unlock()
  }

  private var shouldStop: Bool {
    lock.lock()
    defer { lock.unlock() }
    return stopRequested
  }

  // MARK: - Latency

  /// TCP latency for each profile; updates store; reports progress.
  /// Default concurrency is modest — high parallelism made RTTs look identical.
  func runURLTest(
    profiles: [VPNProfile],
    concurrency: Int = 3,
    onProgress: @escaping (_ index: Int, _ total: Int, _ profile: VPNProfile, _ ms: Int) -> Void,
    onFinished: @escaping (_ cancelled: Bool) -> Void
  ) {
    guard begin() else {
      onFinished(false)
      return
    }
    let list = profiles
    let total = list.count
    guard total > 0 else {
      end()
      onFinished(false)
      return
    }

    Task.detached(priority: .userInitiated) { [weak self] in
      guard let self else { return }
      let limit = max(1, min(concurrency, 32))
      var nextIndex = 0
      let indexLock = NSLock()

      await withTaskGroup(of: Void.self) { group in
        for _ in 0 ..< min(limit, total) {
          group.addTask {
            while true {
              if self.shouldStop { return }
              indexLock.lock()
              let i = nextIndex
              nextIndex += 1
              indexLock.unlock()
              guard i < list.count else { return }
              let profile = list[i]
              let ms = await LatencyTester.testProfile(profile)
              if self.shouldStop { return }
              await MainActor.run {
                onProgress(i + 1, total, profile, ms)
              }
            }
          }
        }
      }

      let cancelled = self.shouldStop
      self.end()
      await MainActor.run {
        onFinished(cancelled)
      }
    }
  }

  /// HTTP URL test on the current path (Throne “Test Current”).
  func runCurrentURLTest(
    onResult: @escaping (Int) -> Void,
    onFinished: @escaping (_ cancelled: Bool) -> Void
  ) {
    guard begin() else {
      onFinished(false)
      return
    }
    Task.detached(priority: .userInitiated) { [weak self] in
      guard let self else { return }
      let ms = await LatencyTester.httpURLMs()
      let cancelled = self.shouldStop
      self.end()
      await MainActor.run {
        if !cancelled { onResult(ms) }
        onFinished(cancelled)
      }
    }
  }

  // MARK: - Speed

  /// Timed download + upload on the current path for each profile (sequential).
  /// Throughput reflects the active network / tunnel; results are stored per profile id.
  func runSpeedTests(
    profiles: [VPNProfile],
    onProfileStart: @escaping (_ profile: VPNProfile) -> Void,
    onLiveProgress: @escaping (
      _ profile: VPNProfile,
      _ phase: SpeedTestPhase,
      _ mbps: Double,
      _ bytes: Int64,
      _ completedDownloadMbps: Double?
    ) -> Void,
    onProfileFinished: @escaping (
      _ index: Int,
      _ total: Int,
      _ profile: VPNProfile,
      _ result: BidirectionalSpeedTestResult
    ) -> Void,
    onFinished: @escaping (_ cancelled: Bool) -> Void
  ) {
    guard begin() else {
      onFinished(false)
      return
    }
    let list = profiles
    let total = list.count
    guard total > 0 else {
      end()
      onFinished(false)
      return
    }

    Task.detached(priority: .userInitiated) { [weak self] in
      guard let self else { return }
      for (offset, profile) in list.enumerated() {
        if self.shouldStop { break }
        await MainActor.run {
          onProfileStart(profile)
        }

        let download = await self.speedTester.runDownload { mbps, bytes in
          Task { @MainActor in
            onLiveProgress(profile, .download, mbps, bytes, nil)
          }
        }

        if download.cancelled || self.shouldStop {
          let result = BidirectionalSpeedTestResult(download: download, upload: .skippedCancelled)
          await MainActor.run {
            onProfileFinished(offset + 1, total, profile, result)
          }
          break
        }

        let completedDownloadMbps = download.persistedMbps ?? download.mbps
        let upload = await self.speedTester.runUpload { mbps, bytes in
          Task { @MainActor in
            onLiveProgress(profile, .upload, mbps, bytes, completedDownloadMbps)
          }
        }

        let result = BidirectionalSpeedTestResult(download: download, upload: upload)
        if self.shouldStop && result.cancelled {
          await MainActor.run {
            onProfileFinished(offset + 1, total, profile, result)
          }
          break
        }
        await MainActor.run {
          onProfileFinished(offset + 1, total, profile, result)
        }
      }
      let cancelled = self.shouldStop
      self.end()
      await MainActor.run {
        onFinished(cancelled)
      }
    }
  }
}
