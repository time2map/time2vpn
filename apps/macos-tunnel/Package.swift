// swift-tools-version: 5.9
import PackageDescription

// Documentation / early unit-test package. Production Tunnel ships as an
// Xcode Network Extension target (appex), not as a pure SPM product.
let package = Package(
  name: "ScepterTunnelStub",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "ScepterTunnelStub", targets: ["ScepterTunnelStub"])
  ],
  targets: [
    .target(
      name: "ScepterTunnelStub",
      path: "ScepterTunnel",
      exclude: [
        "ScepterTunnel.entitlements",
        "Assets.xcassets",
        // Host UI lives in the Xcode app target (@main).
        "AppDelegate.swift",
        "MainWindowController.swift",
        "TrayController.swift",
        "ProfileStore.swift",
      ]
    )
  ]
)
