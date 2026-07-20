import AppKit
import NetworkExtension

/// Throne/NekoBox-inspired main window: toolbar + group tabs + profile table + log + Start/Stop.
final class MainWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTabViewDelegate {
  private let store = ProfileStore.shared

  private var groupTabView: NSTabView!
  private var profilesTable: NSTableView!
  private var logView: NSTextView!
  private var runningLabel: NSTextField!
  private var statsLabel: NSTextField!
  private var startStopButton: NSButton!
  private var latencyLabel: NSTextField!
  private var profileTitleLabel: NSTextField!
  private var tunCheckbox: NSButton!

  private var vpnStatus: NEVPNStatus = .invalid
  private var isStarting = false
  private var isStopping = false

  var onAppendReady: (() -> Void)?

  convenience init() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Time2VPN"
    window.minSize = NSSize(width: 800, height: 520)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = false
    window.backgroundColor = Theme.windowBackground
    // Place on the active screen before ordering front (center() alone can be flaky pre-runloop).
    if let screen = NSScreen.main ?? NSScreen.screens.first {
      let visible = screen.visibleFrame
      let size = NSSize(width: 960, height: 640)
      let origin = NSPoint(
        x: visible.midX - size.width / 2,
        y: visible.midY - size.height / 2
      )
      window.setFrame(NSRect(origin: origin, size: size), display: false)
    } else {
      window.center()
    }
    self.init(window: window)
    window.delegate = self
    window.contentView = buildContent()
    reloadGroups()
    refreshSelectionUI()
    appendLog("Time2VPN host ready (Throne-style shell). Profiles are stubs until SQLite lands.")
    appendLog("Packet Tunnel: \(TunnelHost.tunnelBundleID)")
  }

  // MARK: - Layout

  private func buildContent() -> NSView {
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = Theme.windowBackground.cgColor

    let toolbar = buildToolbar()
    let splitter = NSSplitView()
    splitter.isVertical = false
    splitter.dividerStyle = .thin
    splitter.arrangesAllSubviews = true

    let upper = buildUpperPane()
    let lower = buildLogPane()
    splitter.addArrangedSubview(upper)
    splitter.addArrangedSubview(lower)
    splitter.setHoldingPriority(.defaultLow, forSubviewAt: 1)

    let statusBar = buildStatusBar()

    root.addSubview(toolbar)
    root.addSubview(splitter)
    root.addSubview(statusBar)

    toolbar.translatesAutoresizingMaskIntoConstraints = false
    splitter.translatesAutoresizingMaskIntoConstraints = false
    statusBar.translatesAutoresizingMaskIntoConstraints = false

    NSLayoutConstraint.activate([
      toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
      toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
      toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
      toolbar.heightAnchor.constraint(equalToConstant: 72),

      splitter.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 6),
      splitter.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
      splitter.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
      splitter.bottomAnchor.constraint(equalTo: statusBar.topAnchor, constant: -4),

      statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
      statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
      statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -6),
      statusBar.heightAnchor.constraint(equalToConstant: 22),

      upper.heightAnchor.constraint(greaterThanOrEqualToConstant: 220),
      lower.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
    ])

    DispatchQueue.main.async { [weak splitter] in
      guard let splitter, splitter.bounds.height > 0 else { return }
      splitter.setPosition(splitter.bounds.height * 0.62, ofDividerAt: 0)
    }

    return root
  }

  private func buildToolbar() -> NSView {
    let bar = NSView()
    bar.wantsLayer = true

    let appBtn = makeToolbarButton("Application", menu: applicationMenu())
    let prefsBtn = makeToolbarButton("Settings", menu: settingsMenu())
    let routingBtn = makeToolbarButton("Routing", menu: placeholderMenu("Routing"))
    let testingBtn = makeToolbarButton("Testing", menu: placeholderMenu("Testing"))
    let toolsBtn = makeToolbarButton("Tools", menu: placeholderMenu("Tools"))

    startStopButton = NSButton(title: "Start", target: self, action: #selector(toggleStartStop))
    startStopButton.bezelStyle = .regularSquare
    startStopButton.font = .systemFont(ofSize: 15, weight: .semibold)
    startStopButton.wantsLayer = true
    startStopButton.layer?.cornerRadius = 28
    startStopButton.focusRingType = .none

    tunCheckbox = NSButton(checkboxWithTitle: "Tun Mode", target: nil, action: nil)
    tunCheckbox.state = .on
    tunCheckbox.isEnabled = false
    tunCheckbox.toolTip = "Always on for Network Extension packet tunnel"

    let dnsBox = NSButton(checkboxWithTitle: "System DNS", target: nil, action: nil)
    dnsBox.state = .off
    dnsBox.isEnabled = false

    let proxyBox = NSButton(checkboxWithTitle: "System Proxy", target: nil, action: nil)
    proxyBox.state = .off
    proxyBox.isEnabled = false

    let modes = NSStackView(views: [tunCheckbox, dnsBox, proxyBox])
    modes.orientation = .vertical
    modes.alignment = .leading
    modes.spacing = 2

    profileTitleLabel = label("—", size: 13, weight: .semibold)
    latencyLabel = label("Latency: —", size: 11, weight: .regular)
    latencyLabel.textColor = Theme.secondaryText
    statsLabel = label("↑ 0 B/s   ↓ 0 B/s", size: 11, weight: .regular)
    statsLabel.textColor = Theme.secondaryText
    statsLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    let infoStack = NSStackView(views: [profileTitleLabel, latencyLabel, statsLabel])
    infoStack.orientation = .vertical
    infoStack.alignment = .leading
    infoStack.spacing = 2

    let left = NSStackView(views: [appBtn, prefsBtn, routingBtn, testingBtn, toolsBtn])
    left.orientation = .horizontal
    left.spacing = 4
    left.alignment = .centerY

    let startStop = startStopButton!
    for v: NSView in [left, startStop, modes, infoStack] {
      bar.addSubview(v)
      v.translatesAutoresizingMaskIntoConstraints = false
    }

    NSLayoutConstraint.activate([
      left.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
      left.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

      startStop.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 16),
      startStop.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      startStop.widthAnchor.constraint(equalToConstant: 56),
      startStop.heightAnchor.constraint(equalToConstant: 56),

      modes.leadingAnchor.constraint(equalTo: startStop.trailingAnchor, constant: 14),
      modes.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

      infoStack.leadingAnchor.constraint(equalTo: modes.trailingAnchor, constant: 18),
      infoStack.trailingAnchor.constraint(lessThanOrEqualTo: bar.trailingAnchor),
      infoStack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
    ])

    updateStartStopAppearance()
    return bar
  }

  private func buildUpperPane() -> NSView {
    let container = NSView()
    container.wantsLayer = true
    container.layer?.backgroundColor = Theme.panelBackground.cgColor
    container.layer?.cornerRadius = 4
    container.layer?.borderWidth = 1
    container.layer?.borderColor = Theme.border.cgColor

    groupTabView = NSTabView()
    groupTabView.tabViewType = .topTabsBezelBorder
    groupTabView.drawsBackground = false
    // Do not set delegate until after status/toolbar outlets exist — adding a tab
    // can fire didSelect → refreshSelectionUI and crash on IUO outlets.
    groupTabView.font = .systemFont(ofSize: 12)

    profilesTable = NSTableView()
    profilesTable.style = .plain
    profilesTable.rowHeight = 28
    profilesTable.usesAlternatingRowBackgroundColors = true
    profilesTable.backgroundColor = Theme.panelBackground
    profilesTable.gridColor = Theme.border
    profilesTable.gridStyleMask = .solidHorizontalGridLineMask
    profilesTable.allowsMultipleSelection = false
    profilesTable.allowsEmptySelection = false
    profilesTable.delegate = self
    profilesTable.dataSource = self
    profilesTable.target = self
    profilesTable.doubleAction = #selector(tableDoubleClicked)

    addColumn("name", title: "Profile", width: 180)
    addColumn("type", title: "Type", width: 80)
    addColumn("address", title: "Address", width: 220)
    addColumn("latency", title: "Latency", width: 80)
    addColumn("traffic", title: "Traffic", width: 80)

    let scroll = NSScrollView()
    scroll.documentView = profilesTable
    scroll.hasVerticalScroller = true
    scroll.borderType = .noBorder
    scroll.drawsBackground = false

    // Embed table inside a placeholder tab content; real tabs rebuilt in reloadGroups.
    let tabContent = NSView()
    tabContent.addSubview(scroll)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: tabContent.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: tabContent.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: tabContent.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: tabContent.bottomAnchor),
    ])

    let item = NSTabViewItem(identifier: "placeholder")
    item.label = "Default"
    item.view = tabContent
    groupTabView.addTabViewItem(item)

    container.addSubview(groupTabView)
    groupTabView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      groupTabView.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
      groupTabView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
      groupTabView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
      groupTabView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
    ])

    // Keep a single shared scroll/table; tabs only switch selection.
    self.sharedTableScroll = scroll
    return container
  }

  private var sharedTableScroll: NSScrollView?

  private func buildLogPane() -> NSView {
    let container = NSView()
    container.wantsLayer = true
    container.layer?.backgroundColor = Theme.logBackground.cgColor
    container.layer?.cornerRadius = 4
    container.layer?.borderWidth = 1
    container.layer?.borderColor = Theme.border.cgColor

    let header = label("Log", size: 11, weight: .medium)
    header.textColor = Theme.secondaryText

    logView = NSTextView()
    logView.isEditable = false
    logView.isRichText = false
    logView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    logView.textColor = Theme.logText
    logView.backgroundColor = Theme.logBackground
    logView.autoresizingMask = [.width]

    let scroll = NSScrollView()
    scroll.documentView = logView
    scroll.hasVerticalScroller = true
    scroll.borderType = .noBorder
    scroll.drawsBackground = false

    container.addSubview(header)
    container.addSubview(scroll)
    header.translatesAutoresizingMaskIntoConstraints = false
    scroll.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
      header.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
      scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
      scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    return container
  }

  private func buildStatusBar() -> NSView {
    runningLabel = label("Not running", size: 11, weight: .regular)
    runningLabel.textColor = Theme.secondaryText
    return runningLabel
  }

  // MARK: - Menus / chrome helpers

  private func makeToolbarButton(_ title: String, menu: NSMenu) -> NSPopUpButton {
    let btn = NSPopUpButton(frame: .zero, pullsDown: true)
    btn.font = .systemFont(ofSize: 11)
    btn.bezelStyle = .texturedRounded
    btn.menu = menu
    // Pull-down first item is the visible title.
    let titleItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    menu.insertItem(titleItem, at: 0)
    btn.selectItem(at: 0)
    return btn
  }

  private func applicationMenu() -> NSMenu {
    let m = NSMenu()
    m.addItem(withTitle: "About Time2VPN", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    m.addItem(.separator())
    m.addItem(withTitle: "Quit Time2VPN", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    return m
  }

  private func settingsMenu() -> NSMenu {
    let m = NSMenu()
    let prefs = m.addItem(withTitle: "Preferences…", action: #selector(showPreferencesPlaceholder), keyEquivalent: ",")
    prefs.target = self
    return m
  }

  private func placeholderMenu(_ name: String) -> NSMenu {
    let m = NSMenu()
    let item = m.addItem(withTitle: "\(name) (coming soon)", action: #selector(showPlaceholder), keyEquivalent: "")
    item.target = self
    return m
  }

  private func label(_ text: String, size: CGFloat, weight: NSFont.Weight) -> NSTextField {
    let f = NSTextField(labelWithString: text)
    f.font = .systemFont(ofSize: size, weight: weight)
    f.textColor = Theme.primaryText
    f.lineBreakMode = .byTruncatingTail
    return f
  }

  private func addColumn(_ id: String, title: String, width: CGFloat) {
    let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
    col.title = title
    col.width = width
    col.minWidth = 48
    profilesTable.addTableColumn(col)
  }

  // MARK: - Data

  private func reloadGroups() {
    guard let scroll = sharedTableScroll else { return }
    groupTabView.delegate = nil
    while groupTabView.numberOfTabViewItems > 0 {
      groupTabView.removeTabViewItem(groupTabView.tabViewItem(at: 0))
    }
    for group in store.groups {
      let content = NSView()
      // Re-parent shared scroll into the selected tab only when selected.
      let item = NSTabViewItem(identifier: group.id)
      item.label = group.name
      item.view = content
      groupTabView.addTabViewItem(item)
    }
    groupTabView.delegate = self
    if let idx = store.groups.firstIndex(where: { $0.id == store.selectedGroupID }) {
      groupTabView.selectTabViewItem(at: idx)
      attachTable(to: groupTabView.tabViewItem(at: idx), scroll: scroll)
    }
    profilesTable.reloadData()
    selectStoredProfileRow()
  }

  private func attachTable(to item: NSTabViewItem?, scroll: NSScrollView) {
    guard let view = item?.view else { return }
    scroll.removeFromSuperview()
    view.addSubview(scroll)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: view.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
  }

  private func selectStoredProfileRow() {
    let list = store.profiles(inGroup: store.selectedGroupID)
    if let id = store.selectedProfileID, let row = list.firstIndex(where: { $0.id == id }) {
      profilesTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    } else if !list.isEmpty {
      profilesTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
      store.selectProfile(list[0].id)
    }
  }

  private func refreshSelectionUI() {
    guard let profileTitleLabel, let latencyLabel else { return }
    let profile = store.selectedProfile
    profileTitleLabel.stringValue = profile?.name ?? "No profile selected"
    if let ms = profile?.latencyMs {
      latencyLabel.stringValue = "Latency: \(ms) ms"
    } else {
      latencyLabel.stringValue = "Latency: —"
    }
    updateRunningLabel()
    updateStartStopAppearance()
  }

  private func updateRunningLabel() {
    guard let runningLabel else { return }
    let name = store.selectedProfile?.name ?? "—"
    switch vpnStatus {
    case .connected:
      runningLabel.stringValue = "Running: \(name)"
    case .connecting, .reasserting:
      runningLabel.stringValue = "Connecting: \(name)"
    case .disconnecting:
      runningLabel.stringValue = "Stopping: \(name)"
    default:
      runningLabel.stringValue = isStarting ? "Starting: \(name)" : "Not running"
    }
  }

  private var isConnectedLike: Bool {
    switch vpnStatus {
    case .connected, .connecting, .reasserting, .disconnecting:
      return true
    default:
      return isStarting
    }
  }

  private func updateStartStopAppearance() {
    guard let startStopButton else { return }
    let running = isConnectedLike && !isStopping
    if isStarting {
      startStopButton.title = "…"
      startStopButton.contentTintColor = Theme.accent
    } else if isStopping {
      startStopButton.title = "…"
      startStopButton.contentTintColor = Theme.danger
    } else if running {
      startStopButton.title = "Stop"
      startStopButton.contentTintColor = Theme.danger
    } else {
      startStopButton.title = "Start"
      startStopButton.contentTintColor = Theme.accent
    }
    startStopButton.isEnabled = store.selectedProfile != nil || running
  }

  // MARK: - Public API for AppDelegate / tray

  func showMainWindow() {
    guard let window else { return }
    // Ensure a usable frame if the window was never laid out (or restored oddly).
    if window.frame.width < 200 || window.frame.height < 200 {
      window.setFrame(NSRect(x: 0, y: 0, width: 960, height: 640), display: false)
      window.center()
    }
    window.collectionBehavior.insert(.moveToActiveSpace)
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
    NSApp.activate(ignoringOtherApps: true)
  }

  func appendLog(_ line: String) {
    guard let logView else { return }
    let stamp = Self.timeFormatter.string(from: Date())
    let text = "[\(stamp)] \(line)\n"
    logView.textStorage?.append(NSAttributedString(string: text, attributes: [
      .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
      .foregroundColor: Theme.logText,
    ]))
    logView.scrollToEndOfDocument(nil)
  }

  func applyVPNStatus(_ status: NEVPNStatus) {
    vpnStatus = status
    isStarting = false
    if status == .disconnected || status == .invalid {
      isStopping = false
    }
    if status == .connected {
      isStopping = false
    }
    updateRunningLabel()
    updateStartStopAppearance()
    let text: String
    switch status {
    case .invalid: text = "invalid"
    case .disconnected: text = "disconnected"
    case .connecting: text = "connecting"
    case .connected: text = "connected"
    case .reasserting: text = "reasserting"
    case .disconnecting: text = "disconnecting"
    @unknown default: text = "unknown"
    }
    appendLog("NE status → \(text)")
  }

  var statusSummary: String {
    switch vpnStatus {
    case .connected: return "connected"
    case .connecting: return "connecting"
    case .disconnecting: return "disconnecting"
    case .reasserting: return "reasserting"
    case .disconnected: return "disconnected"
    case .invalid: return isStarting ? "starting" : "idle"
    @unknown default: return "unknown"
    }
  }

  var trayIsConnected: Bool {
    switch vpnStatus {
    case .connected, .connecting, .reasserting:
      return true
    default:
      return false
    }
  }

  func startFromUI() {
    guard store.selectedProfile != nil else {
      appendLog("Select a profile before Start.")
      return
    }
    guard !isConnectedLike || vpnStatus == .disconnected || vpnStatus == .invalid else { return }
    isStarting = true
    isStopping = false
    updateStartStopAppearance()
    updateRunningLabel()
    let name = store.selectedProfile?.name ?? "?"
    appendLog("Start requested → \(name)")
    TunnelHost.startVPN { [weak self] error in
      DispatchQueue.main.async {
        guard let self else { return }
        if let error {
          self.isStarting = false
          self.appendLog("Start error: \(error.localizedDescription)")
          self.updateStartStopAppearance()
          self.updateRunningLabel()
        } else {
          self.appendLog("startVPNTunnel accepted by system")
        }
      }
    }
  }

  func stopFromUI() {
    isStopping = true
    isStarting = false
    updateStartStopAppearance()
    updateRunningLabel()
    appendLog("Stop requested")
    TunnelHost.stopVPN { [weak self] error in
      DispatchQueue.main.async {
        guard let self else { return }
        if let error {
          self.isStopping = false
          self.appendLog("Stop error: \(error.localizedDescription)")
          self.updateStartStopAppearance()
          self.updateRunningLabel()
        } else {
          self.appendLog("stopVPNTunnel accepted by system")
        }
      }
    }
  }

  // MARK: - Actions

  @objc private func toggleStartStop() {
    if isConnectedLike && vpnStatus != .disconnected && vpnStatus != .invalid {
      stopFromUI()
    } else {
      startFromUI()
    }
  }

  @objc private func tableDoubleClicked() {
    startFromUI()
  }

  @objc private func showPreferencesPlaceholder() {
    appendLog("Preferences — placeholder (Qt Settings dialog later).")
  }

  @objc private func showPlaceholder(_ sender: Any?) {
    appendLog("Menu action placeholder.")
  }

  // MARK: - NSTabViewDelegate

  func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
    guard let id = tabViewItem?.identifier as? Int else { return }
    store.selectGroup(id)
    if let scroll = sharedTableScroll {
      attachTable(to: tabViewItem, scroll: scroll)
    }
    profilesTable.reloadData()
    selectStoredProfileRow()
    refreshSelectionUI()
  }

  // MARK: - NSTableView

  func numberOfRows(in tableView: NSTableView) -> Int {
    store.profiles(inGroup: store.selectedGroupID).count
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let list = store.profiles(inGroup: store.selectedGroupID)
    guard row < list.count, let col = tableColumn else { return nil }
    let p = list[row]
    let value: String
    switch col.identifier.rawValue {
    case "name": value = p.name
    case "type": value = p.type
    case "address": value = p.address
    case "latency":
      value = p.latencyMs.map { "\($0) ms" } ?? "—"
    case "traffic": value = p.traffic
    default: value = ""
    }
    let id = NSUserInterfaceItemIdentifier("cell")
    let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView
      ?? {
        let c = NSTableCellView()
        c.identifier = id
        let tf = NSTextField(labelWithString: "")
        tf.font = .systemFont(ofSize: 12)
        tf.textColor = Theme.primaryText
        tf.lineBreakMode = .byTruncatingTail
        tf.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(tf)
        c.textField = tf
        NSLayoutConstraint.activate([
          tf.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 4),
          tf.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -4),
          tf.centerYAnchor.constraint(equalTo: c.centerYAnchor),
        ])
        return c
      }()
    cell.textField?.stringValue = value
    if col.identifier.rawValue == "latency", p.latencyMs == nil {
      cell.textField?.textColor = Theme.secondaryText
    } else {
      cell.textField?.textColor = Theme.primaryText
    }
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    let row = profilesTable.selectedRow
    let list = store.profiles(inGroup: store.selectedGroupID)
    guard row >= 0, row < list.count else { return }
    store.selectProfile(list[row].id)
    refreshSelectionUI()
  }

  // MARK: - Window

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    // Throne UX: hide to tray instead of quit.
    sender.orderOut(nil)
    appendLog("Window hidden — use menu bar icon or Dock to restore.")
    return false
  }

  private static let timeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
  }()
}

private enum Theme {
  static let windowBackground = NSColor(calibratedRed: 0.14, green: 0.14, blue: 0.15, alpha: 1)
  static let panelBackground = NSColor(calibratedRed: 0.17, green: 0.17, blue: 0.18, alpha: 1)
  static let logBackground = NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)
  static let border = NSColor(calibratedRed: 0.28, green: 0.28, blue: 0.30, alpha: 1)
  static let primaryText = NSColor(calibratedWhite: 0.90, alpha: 1)
  static let secondaryText = NSColor(calibratedWhite: 0.62, alpha: 1)
  static let logText = NSColor(calibratedRed: 0.72, green: 0.80, blue: 0.70, alpha: 1)
  static let accent = NSColor(calibratedRed: 0.30, green: 0.72, blue: 0.45, alpha: 1)
  static let danger = NSColor(calibratedRed: 0.85, green: 0.35, blue: 0.32, alpha: 1)
}
