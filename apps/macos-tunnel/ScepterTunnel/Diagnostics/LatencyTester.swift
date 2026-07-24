import Darwin
import Foundation

/// Host-side latency probes (Throne URL-test analogue without a temp sing-box instance).
/// - TCP connect to the profile server measures server reachability/RTT.
/// - HTTP GET to the configured latency URL measures the current network path.
enum LatencyTester {
  /// TCP connect RTT to `host:port` via BSD `connect()` + `SO_SNDTIMEO`.
  /// Prefer this over NWConnection `.ready`, which can flatten RTTs under some stacks.
  static func tcpConnectMs(host: String, port: Int, timeoutMs: Int = TestDefaults.latencyTimeoutMs) async -> Int {
    guard !host.isEmpty, port > 0, port <= 65_535 else { return -1 }

    return await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(returning: bsdConnectMs(host: host, port: port, timeoutMs: timeoutMs))
      }
    }
  }

  /// HTTP GET RTT to the latency URL (current path — direct or via active VPN).
  static func httpURLMs(
    urlString: String = TestDefaults.latencyURL,
    timeoutMs: Int = TestDefaults.latencyTimeoutMs
  ) async -> Int {
    guard let url = URL(string: urlString) else { return -1 }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = max(0.5, TimeInterval(timeoutMs) / 1_000)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

    // Ephemeral session avoids connection-pool reuse that flattens RTTs.
    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForRequest = request.timeoutInterval
    config.timeoutIntervalForResource = request.timeoutInterval
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    let started = CFAbsoluteTimeGetCurrent()
    do {
      let (_, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse else { return -1 }
      guard (200 ..< 500).contains(http.statusCode) else { return -1 }
      return max(1, Int((CFAbsoluteTimeGetCurrent() - started) * 1_000))
    } catch {
      return -1
    }
  }

  /// Profile probe: TCP to outbound server (profile-specific, like Throne per-outbound dial RTT).
  static func testProfile(_ profile: VPNProfile) async -> Int {
    await tcpConnectMs(host: profile.outbound.server, port: profile.outbound.serverPort)
  }

  // MARK: - BSD connect

  private static func bsdConnectMs(host: String, port: Int, timeoutMs: Int) -> Int {
    var hints = addrinfo(
      ai_flags: AI_ADDRCONFIG,
      ai_family: AF_UNSPEC,
      ai_socktype: SOCK_STREAM,
      ai_protocol: IPPROTO_TCP,
      ai_addrlen: 0,
      ai_canonname: nil,
      ai_addr: nil,
      ai_next: nil
    )
    var result: UnsafeMutablePointer<addrinfo>?
    let portStr = String(port)
    let gai = host.withCString { hostC in
      portStr.withCString { portC in
        getaddrinfo(hostC, portC, &hints, &result)
      }
    }
    guard gai == 0, let first = result else { return -1 }
    defer { freeaddrinfo(first) }

    let timeoutSec = max(1, timeoutMs / 1_000)
    let timeoutUsec = (timeoutMs % 1_000) * 1_000
    var cursor: UnsafeMutablePointer<addrinfo>? = first
    while let ai = cursor {
      defer { cursor = ai.pointee.ai_next }
      let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
      if fd < 0 { continue }
      defer { close(fd) }

      var tv = timeval(tv_sec: time_t(timeoutSec), tv_usec: suseconds_t(timeoutUsec))
      _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
      _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

      let started = CFAbsoluteTimeGetCurrent()
      let rc = connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen)
      if rc == 0 {
        return max(1, Int((CFAbsoluteTimeGetCurrent() - started) * 1_000))
      }
      // Try next address (IPv4/IPv6) on failure.
    }
    return -1
  }
}
