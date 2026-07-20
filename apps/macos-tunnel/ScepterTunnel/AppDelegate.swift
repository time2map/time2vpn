import AppKit
import Foundation
import NetworkExtension

/// Time2VPN host — Throne/NekoBox-style shell over NETunnelProviderManager.
/// Qt host (apps/desktop) is the longer-term UI; this AppKit shell ships now because Qt6 is not on this machine.
/// Entry point is `main.swift` (not `@main`) so the delegate is retained and installed.
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var mainWC: MainWindowController?
  private var tray: TrayController?
  private var didStartUI = false

  /// Idempotent UI bring-up. Called from `main.swift` (guaranteed) and again from
  /// `applicationDidFinishLaunching` if AppKit delivers it.
  func startUIIfNeeded() {
    guard !didStartUI else {
      showMainWindow()
      return
    }
    didStartUI = true

    fputs("[Time2VPN] startUIIfNeeded\n", stderr)
    fflush(stderr)

    NSApp.setActivationPolicy(.regular)
    NSApp.appearance = NSAppearance(named: .darkAqua)
    installMainMenu()

    let wc = MainWindowController()
    mainWC = wc
    wc.showMainWindow()

    let tray = TrayController()
    tray.onShowWindow = { [weak self] in self?.showMainWindow() }
    tray.onConnect = { [weak self] in self?.mainWC?.startFromUI() }
    tray.onDisconnect = { [weak self] in self?.mainWC?.stopFromUI() }
    self.tray = tray
    syncTray()

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(vpnStatusChanged),
      name: .NEVPNStatusDidChange,
      object: nil
    )

    let frames = NSApp.windows.map { "\($0.title):\($0.frame.size)" }
    fputs("[Time2VPN] UI ready; windows=\(frames)\n", stderr)
    fflush(stderr)

    DispatchQueue.main.async { [weak self] in
      self?.showMainWindow()
    }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    fputs("[Time2VPN] applicationDidFinishLaunching\n", stderr)
    fflush(stderr)
    startUIIfNeeded()
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    showMainWindow()
    return true
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Keep running in tray (Throne UX).
    false
  }

  private func showMainWindow() {
    mainWC?.showMainWindow()
  }

  private func installMainMenu() {
    let mainMenu = NSMenu()

    let appItem = NSMenuItem()
    mainMenu.addItem(appItem)
    let appMenu = NSMenu()
    appItem.submenu = appMenu
    appMenu.addItem(withTitle: "About Time2VPN", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "Quit Time2VPN", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

    let fileItem = NSMenuItem()
    mainMenu.addItem(fileItem)
    let fileMenu = NSMenu(title: "File")
    fileItem.submenu = fileMenu
    let show = fileMenu.addItem(withTitle: "Show Main Window", action: #selector(menuShowWindow), keyEquivalent: "0")
    show.keyEquivalentModifierMask = [.command]
    show.target = self
    fileMenu.addItem(.separator())
    fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

    let editItem = NSMenuItem()
    mainMenu.addItem(editItem)
    let editMenu = NSMenu(title: "Edit")
    editItem.submenu = editMenu
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

    let prefsItem = NSMenuItem()
    mainMenu.addItem(prefsItem)
    let prefsMenu = NSMenu(title: "Preferences")
    prefsItem.submenu = prefsMenu
    let openPrefs = prefsMenu.addItem(withTitle: "Preferences…", action: #selector(menuPreferences), keyEquivalent: ",")
    openPrefs.target = self

    NSApp.mainMenu = mainMenu
  }

  @objc private func menuShowWindow() {
    showMainWindow()
  }

  @objc private func menuPreferences() {
    mainWC?.appendLog("Preferences — placeholder.")
    showMainWindow()
  }

  @objc private func vpnStatusChanged(_ note: Notification) {
    guard let conn = note.object as? NEVPNConnection else { return }
    DispatchQueue.main.async { [weak self] in
      self?.mainWC?.applyVPNStatus(conn.status)
      self?.syncTray()
    }
  }

  private func syncTray() {
    guard let mainWC else { return }
    tray?.update(
      statusText: mainWC.statusSummary,
      isConnected: mainWC.trayIsConnected,
      canConnect: ProfileStore.shared.selectedProfile != nil
    )
  }
}
