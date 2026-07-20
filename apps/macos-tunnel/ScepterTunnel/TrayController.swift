import AppKit

/// System tray (menu bar extra) — core Throne/NekoBox UX for Connect/Disconnect while window is hidden.
final class TrayController: NSObject {
  private let statusItem: NSStatusItem
  private let menu = NSMenu()
  private let showItem = NSMenuItem(title: "Show Time2VPN", action: #selector(showWindow), keyEquivalent: "")
  private let connectItem = NSMenuItem(title: "Connect", action: #selector(connect), keyEquivalent: "")
  private let disconnectItem = NSMenuItem(title: "Disconnect", action: #selector(disconnect), keyEquivalent: "")
  private let statusItemLabel = NSMenuItem(title: "Status: idle", action: nil, keyEquivalent: "")

  var onShowWindow: (() -> Void)?
  var onConnect: (() -> Void)?
  var onDisconnect: (() -> Void)?

  override init() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    super.init()

    if let button = statusItem.button {
      button.image = Self.trayImage(connected: false)
      button.image?.isTemplate = true
      button.toolTip = "Time2VPN"
    }

    statusItemLabel.isEnabled = false
    showItem.target = self
    connectItem.target = self
    disconnectItem.target = self

    menu.addItem(statusItemLabel)
    menu.addItem(.separator())
    menu.addItem(showItem)
    menu.addItem(.separator())
    menu.addItem(connectItem)
    menu.addItem(disconnectItem)
    menu.addItem(.separator())
    let quit = NSMenuItem(title: "Quit Time2VPN", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    menu.addItem(quit)
    statusItem.menu = menu
  }

  func update(statusText: String, isConnected: Bool, canConnect: Bool) {
    statusItemLabel.title = "Status: \(statusText)"
    connectItem.isEnabled = canConnect && !isConnected
    disconnectItem.isEnabled = isConnected
    statusItem.button?.image = Self.trayImage(connected: isConnected)
    statusItem.button?.image?.isTemplate = true
  }

  @objc private func showWindow() {
    onShowWindow?()
  }

  @objc private func connect() {
    onConnect?()
  }

  @objc private func disconnect() {
    onDisconnect?()
  }

  private static func trayImage(connected: Bool) -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let image = NSImage(size: size, flipped: false) { rect in
      let inset = rect.insetBy(dx: 2, dy: 2)
      let path = NSBezierPath(ovalIn: inset)
      if connected {
        NSColor.controlAccentColor.setFill()
        path.fill()
      } else {
        NSColor.labelColor.setStroke()
        path.lineWidth = 1.5
        path.stroke()
      }
      return true
    }
    image.isTemplate = true
    return image
  }
}
