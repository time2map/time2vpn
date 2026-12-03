import AppKit
import NetworkExtension

/// Happ-inspired main window: Home (connect) · Profiles · More.
/// Secondary power features live under More; layout mirrors a future shared SwiftUI/iOS shell.
final class MainWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
  private enum Pane: Int, CaseIterable {
    case home = 0
    case profiles = 1
    case more = 2

    var title: String {
      switch self {
      case .home: return "Home"
      case .profiles: return "Profiles"
      case .more: return "More"
      }
    }

    var symbolName: String {
      switch self {
      case .home: return "house.fill"
      case .profiles: return "list.bullet"
      case .more: return "ellipsis.circle"
      }
    }
  }

  private let store = ProfileStore.shared

  // MARK: Chrome

  private var paneStack: NSView!
  private var homePane: NSView!
  private var profilesPane: NSView!
  private var morePane: NSView!
  private var tabBar: NSView!
  private var tabButtons: [TabBarItemButton] = []
  private var currentPane: Pane = .home

  /// In-window detail page (replaces separate NSWindows for Preferences / Routing / etc.).
  private var detailHost: NSView!
  private var detailTitleLabel: NSTextField!
  private var detailContentHost: NSView!
  private var presentedDetail: NSViewController?

  // MARK: Home

  private var statusTitleLabel: NSTextField!
  private var statusSubtitleLabel: NSTextField!
  private var latencyLabel: NSTextField!
  private var protectionLabel: NSTextField!
  private var checkExitButton: NSButton!
  private var killSwitchEnabled = false
  private var connectButton: ConnectCircleButton!
  private var profileCardButton: ProfileCardButton!

  // MARK: Profiles

  private var groupPopup: NSPopUpButton!
  private var profilesTable: NSTableView!
  private var profilesEmptyView: EmptyStateView!

  // MARK: More / log

  /// Kept alive for the window lifetime so `appendLog` works even when Logs is not visible.
  private var logsPane: LogsViewController!

  // MARK: State

  private var vpnStatus: NEVPNStatus = .invalid
  private var isStarting = false
  private var isStopping = false

  private var profileEditor: ProfileEditorViewController?
  private var routingPane: RoutingViewController?
  private var preferencesPane: PreferencesViewController?
  private var diagnosticsPane: DiagnosticsViewController?
  private var routingNSMenu: NSMenu?
  /// Profile IDs currently measuring download/upload speed (`…` in the list).
  private var speedTestingProfileIDs = Set<Int>()
  private var liveSpeedMbps: [Int: Double] = [:]
  private var liveSpeedPhase: [Int: SpeedTestPhase] = [:]
  private var liveSpeedDownloadMbps: [Int: Double] = [:]
  private var lastSpeedUIRefresh: Date = .distantPast

  private var tunnelLogOffset: UInt64 = 0
  private var tunnelLogTimer: Timer?

  var onAppendReady: (() -> Void)?

  convenience init() {
    // Desktop-comfortable defaults (Happ-like chrome, not phone-width).
    // Height stays within typical laptop visibleFrame (menu bar + Dock excluded).
    let defaultSize = Self.preferredDefaultSize
    let minimumSize = Self.preferredMinimumSize
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: defaultSize),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Time2VPN"
    Self.applyResizeLimits(to: window, minimum: minimumSize)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    HomeTheme.applyAppearance(to: window)
    self.init(window: window)
    window.delegate = self
    window.contentView = buildContent()
    // Content Auto Layout can shrink the frame; re-assert geometry after install.
    Self.applyResizeLimits(to: window, minimum: minimumSize)
    Self.placeMainWindow(window, defaultSize: defaultSize, minimumSize: minimumSize)
    reloadGroups()
    refreshSelectionUI()
    showPane(.home)
    appendLog("Time2VPN host ready — SQLite profiles/routes at \(AppPaths.databasePath())")
    appendLog("Packet Tunnel: \(TunnelHost.tunnelBundleID)")
  }

  private static let preferredDefaultSize = NSSize(width: 680, height: 680)
  private static let preferredMinimumSize = NSSize(width: 520, height: 420)

  private static func visibleWorkArea(for window: NSWindow?) -> NSRect {
    let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first
    return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
  }

  /// Keep resizable, but never larger than the screen's visibleFrame (excludes menu bar + Dock).
  private static func applyResizeLimits(to window: NSWindow, minimum: NSSize) {
    window.styleMask.insert(.resizable)
    let visible = visibleWorkArea(for: window)
    let minW = min(minimum.width, max(320, visible.width))
    let minH = min(minimum.height, max(240, visible.height))
    let maxW = max(minW, visible.width)
    let maxH = max(minH, visible.height)
    window.minSize = NSSize(width: minW, height: minH)
    window.contentMinSize = NSSize(width: minW, height: minH)
    window.maxSize = NSSize(width: maxW, height: maxH)
    window.contentMaxSize = NSSize(width: maxW, height: maxH)
    window.aspectRatio = .zero
    window.resizeIncrements = NSSize(width: 1, height: 1)
  }

  /// Clamp frame into `visibleFrame` so the bottom edge stays above the Dock.
  private static func clampFrame(_ frame: NSRect, to visible: NSRect) -> NSRect {
    var f = frame
    f.size.width = min(max(f.size.width, 1), visible.width)
    f.size.height = min(max(f.size.height, 1), visible.height)
    if f.maxX > visible.maxX { f.origin.x = visible.maxX - f.width }
    if f.maxY > visible.maxY { f.origin.y = visible.maxY - f.height }
    if f.minX < visible.minX { f.origin.x = visible.minX }
    if f.minY < visible.minY { f.origin.y = visible.minY }
    let clipped = f.intersection(visible)
    return clipped.isNull || clipped.isEmpty ? f : clipped
  }

  private static func clampWindowToVisibleFrame(_ window: NSWindow) {
    applyResizeLimits(to: window, minimum: preferredMinimumSize)
    let visible = visibleWorkArea(for: window)
    let clamped = clampFrame(window.frame, to: visible)
    if clamped != window.frame {
      window.setFrame(clamped, display: true)
    }
  }

  private static func placeMainWindow(_ window: NSWindow, defaultSize: NSSize, minimumSize: NSSize) {
    let visible = visibleWorkArea(for: window)
    applyResizeLimits(to: window, minimum: minimumSize)
    let size = NSSize(
      width: min(defaultSize.width, visible.width),
      height: min(defaultSize.height, visible.height)
    )
    let centered = NSRect(
      x: visible.midX - size.width / 2,
      y: visible.midY - size.height / 2,
      width: size.width,
      height: size.height
    )
    window.setFrame(clampFrame(centered, to: visible), display: true)
  }

  // MARK: - Layout

  private func buildContent() -> NSView {
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.windowBackground)

    let brand = HomeTheme.label("Time2VPN", style: .headline, weight: .semibold)
    brand.setAccessibilityRole(.staticText)
    brand.setAccessibilityLabel("Time2VPN")

    let moreMenuButton = NSButton(title: "", target: self, action: #selector(showOverflowMenu(_:)))
    moreMenuButton.bezelStyle = .regularSquare
    moreMenuButton.isBordered = false
    moreMenuButton.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Quick actions")
    moreMenuButton.contentTintColor = HomeTheme.secondaryText
    moreMenuButton.toolTip = "Quick actions"
    moreMenuButton.focusRingType = .exterior
    moreMenuButton.setAccessibilityLabel("Quick actions")

    let topBar = NSStackView(views: [brand, NSView(), moreMenuButton])
    topBar.orientation = .horizontal
    topBar.alignment = .centerY
    topBar.spacing = 8

    homePane = buildHomePane()
    profilesPane = buildProfilesPane()
    morePane = buildMorePane()

    paneStack = NSView()
    // Only the active pane is attached — inactive panes must not contribute Auto Layout
    // (hidden views still participate and can lock window width / collapse scroll docs).

    detailHost = buildDetailHost()
    detailHost.isHidden = true

    tabBar = buildTabBar()

    root.addSubview(topBar)
    root.addSubview(paneStack)
    root.addSubview(detailHost)
    root.addSubview(tabBar)
    topBar.translatesAutoresizingMaskIntoConstraints = false
    paneStack.translatesAutoresizingMaskIntoConstraints = false
    detailHost.translatesAutoresizingMaskIntoConstraints = false
    tabBar.translatesAutoresizingMaskIntoConstraints = false

    // Top bar and ⋯ button must share one height (was 28 vs 40 → AL conflict).
    let topBarControlSize = HomeTheme.minHitTarget - 4
    NSLayoutConstraint.activate([
      topBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
      topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.margin),
      topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      topBar.heightAnchor.constraint(equalToConstant: topBarControlSize),

      paneStack.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
      paneStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      paneStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      paneStack.bottomAnchor.constraint(equalTo: tabBar.topAnchor),

      detailHost.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
      detailHost.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      detailHost.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      detailHost.bottomAnchor.constraint(equalTo: root.bottomAnchor),

      tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      tabBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      tabBar.heightAnchor.constraint(equalToConstant: 68),

      moreMenuButton.widthAnchor.constraint(equalToConstant: topBarControlSize),
      moreMenuButton.heightAnchor.constraint(equalToConstant: topBarControlSize),
    ])

    return root
  }

  private func buildDetailHost() -> NSView {
    let host = NSView()
    host.wantsLayer = true
    host.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.windowBackground)

    let back = NSButton(title: "Back", target: self, action: #selector(popDetail))
    back.bezelStyle = .regularSquare
    back.isBordered = false
    back.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: "Back")
    back.imagePosition = .imageLeading
    back.font = HomeTheme.TextStyle.body.font(weight: .semibold)
    back.contentTintColor = HomeTheme.accent
    back.focusRingType = .exterior
    back.setAccessibilityLabel("Back")
    back.toolTip = "Back"
    back.translatesAutoresizingMaskIntoConstraints = false

    detailTitleLabel = HomeTheme.label("", style: .title3, weight: .semibold)
    detailTitleLabel.lineBreakMode = .byTruncatingMiddle
    detailTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let nav = NSStackView(views: [back, detailTitleLabel, NSView()])
    nav.orientation = .horizontal
    nav.alignment = .centerY
    nav.spacing = 10
    nav.edgeInsets = NSEdgeInsets(top: 0, left: HomeTheme.marginCompact, bottom: 0, right: HomeTheme.marginCompact)

    detailContentHost = NSView()
    detailContentHost.wantsLayer = true

    host.addSubview(nav)
    host.addSubview(detailContentHost)
    nav.translatesAutoresizingMaskIntoConstraints = false
    detailContentHost.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      nav.topAnchor.constraint(equalTo: host.topAnchor),
      nav.leadingAnchor.constraint(equalTo: host.leadingAnchor),
      nav.trailingAnchor.constraint(equalTo: host.trailingAnchor),
      nav.heightAnchor.constraint(equalToConstant: HomeTheme.minHitTarget),

      back.heightAnchor.constraint(greaterThanOrEqualToConstant: HomeTheme.minHitTarget - 8),
      back.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),

      detailContentHost.topAnchor.constraint(equalTo: nav.bottomAnchor),
      detailContentHost.leadingAnchor.constraint(equalTo: host.leadingAnchor),
      detailContentHost.trailingAnchor.constraint(equalTo: host.trailingAnchor),
      detailContentHost.bottomAnchor.constraint(equalTo: host.bottomAnchor),
    ])
    return host
  }

  private func buildTabBar() -> NSView {
    let bar = NSView()
    bar.wantsLayer = true
    bar.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.panelBackground)
    bar.setAccessibilityElement(true)
    bar.setAccessibilityRole(.tabGroup)
    bar.setAccessibilityLabel("Main")

    let border = CALayer()
    border.backgroundColor = HomeTheme.cgColor(HomeTheme.border)
    border.frame = CGRect(x: 0, y: 67, width: 2000, height: 1)
    border.autoresizingMask = [.layerWidthSizable]
    bar.layer?.addSublayer(border)

    let stack = NSStackView()
    stack.orientation = .horizontal
    stack.distribution = .fillEqually
    stack.alignment = .centerY
    stack.spacing = 0

    tabButtons = Pane.allCases.map { pane in
      let btn = TabBarItemButton()
      btn.tag = pane.rawValue
      btn.target = self
      btn.action = #selector(tabClicked(_:))
      btn.configure(title: pane.title, symbol: pane.symbolName)
      stack.addArrangedSubview(btn)
      return btn
    }

    bar.addSubview(stack)
    stack.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: bar.topAnchor, constant: 6),
      stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8),
      stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
      stack.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -10),
    ])
    return bar
  }

  // MARK: Home pane

  private func buildHomePane() -> NSView {
    let pane = NSView()

    statusTitleLabel = HomeTheme.label("Disconnected", style: .largeTitle, weight: .bold)
    statusTitleLabel.alignment = .center
    statusTitleLabel.lineBreakMode = .byWordWrapping
    statusTitleLabel.maximumNumberOfLines = 2
    statusTitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    statusTitleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    statusTitleLabel.preferredMaxLayoutWidth = 400

    statusSubtitleLabel = HomeTheme.label("Click Connect to start", style: .body)
    statusSubtitleLabel.alignment = .center
    statusSubtitleLabel.textColor = HomeTheme.secondaryText
    statusSubtitleLabel.lineBreakMode = .byWordWrapping
    statusSubtitleLabel.maximumNumberOfLines = 3
    statusSubtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    statusSubtitleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    statusSubtitleLabel.preferredMaxLayoutWidth = 400

    latencyLabel = HomeTheme.label(" ", style: .caption1, weight: .medium)
    latencyLabel.alignment = .center
    latencyLabel.textColor = HomeTheme.tertiaryText
    latencyLabel.lineBreakMode = .byTruncatingMiddle

    // Строка защиты: состояние киллсвитча + проверка фактического выхода.
    protectionLabel = HomeTheme.label("Not protected", style: .caption1, weight: .medium)
    protectionLabel.textColor = HomeTheme.tertiaryText
    protectionLabel.lineBreakMode = .byTruncatingMiddle
    checkExitButton = NSButton(title: "Check exit", target: self, action: #selector(checkExitTapped))
    checkExitButton.bezelStyle = .inline
    checkExitButton.isBordered = false
    checkExitButton.font = HomeTheme.TextStyle.caption1.font(weight: .semibold)
    checkExitButton.contentTintColor = HomeTheme.accent
    checkExitButton.setAccessibilityLabel("Check exit IP")

    let protectionRow = NSStackView(views: [protectionLabel, checkExitButton])
    protectionRow.orientation = .horizontal
    protectionRow.alignment = .firstBaseline
    protectionRow.spacing = 10

    connectButton = ConnectCircleButton()
    connectButton.target = self
    connectButton.action = #selector(toggleStartStop)

    profileCardButton = ProfileCardButton()
    profileCardButton.target = self
    profileCardButton.action = #selector(openProfilesPane)

    let hero = NSStackView(views: [statusTitleLabel, statusSubtitleLabel, latencyLabel, protectionRow])
    hero.orientation = .vertical
    hero.alignment = .centerX
    hero.spacing = 6

    // Пустоты по краям: заголовок сверху, кнопка в центре, карточка профиля внизу.
    let topGap = NSView()
    let bottomGap = NSView()
    for gap in [topGap, bottomGap] {
      gap.setContentHuggingPriority(.defaultLow, for: .vertical)
      gap.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }
    let content = NSStackView(views: [hero, topGap, connectButton, bottomGap, profileCardButton])
    content.orientation = .vertical
    content.alignment = .centerX
    content.spacing = 16

    pane.addSubview(content)
    content.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      content.centerXAnchor.constraint(equalTo: pane.centerXAnchor),
      content.topAnchor.constraint(equalTo: pane.topAnchor, constant: 20),
      content.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -16),
      content.leadingAnchor.constraint(greaterThanOrEqualTo: pane.leadingAnchor, constant: HomeTheme.margin),
      content.trailingAnchor.constraint(lessThanOrEqualTo: pane.trailingAnchor, constant: -HomeTheme.margin),
      profileCardButton.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -(HomeTheme.margin * 2)),
      topGap.heightAnchor.constraint(equalTo: bottomGap.heightAnchor),
      connectButton.widthAnchor.constraint(equalToConstant: 88),
      connectButton.heightAnchor.constraint(equalToConstant: 88),
      statusTitleLabel.widthAnchor.constraint(lessThanOrEqualTo: pane.widthAnchor, constant: -(HomeTheme.margin * 2)),
      statusSubtitleLabel.widthAnchor.constraint(lessThanOrEqualTo: pane.widthAnchor, constant: -(HomeTheme.margin * 2)),
    ])

    updateStartStopAppearance()
    return pane
  }

  // MARK: Profiles pane

  private func buildProfilesPane() -> NSView {
    let pane = NSView()

    let title = HomeTheme.label("Profiles", style: .title1, weight: .bold)
    title.lineBreakMode = .byTruncatingMiddle
    title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

    groupPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    groupPopup.font = HomeTheme.TextStyle.body.font(weight: .medium)
    groupPopup.target = self
    groupPopup.action = #selector(groupPopupChanged)
    groupPopup.setAccessibilityLabel("Profile group")

    // Остальные действия (изменить, удалить, тесты) есть в контекстном меню карточки.
    let addBtn = NSButton(title: "New Profile", target: self, action: #selector(showAddMenu(_:)))
    addBtn.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
    addBtn.imagePosition = .imageLeading
    addBtn.bezelStyle = .rounded
    addBtn.font = HomeTheme.TextStyle.callout.font(weight: .semibold)
    addBtn.contentTintColor = HomeTheme.accent
    addBtn.setAccessibilityLabel("New profile")

    let groupCaption = HomeTheme.label("Group", style: .caption1, weight: .medium)
    groupCaption.textColor = HomeTheme.secondaryText
    let groupRow = NSStackView(views: [groupCaption, groupPopup])
    groupRow.orientation = .horizontal
    groupRow.alignment = .centerY
    groupRow.spacing = 8

    // Группа — в шапку, рядом с главным действием: раньше она висела по центру экрана.
    let header = NSStackView(views: [title, NSView(), groupRow, addBtn])
    header.orientation = .horizontal
    header.alignment = .centerY
    header.spacing = 12

    profilesTable = NSTableView()
    profilesTable.style = .plain
    profilesTable.rowHeight = 92
    profilesTable.usesAlternatingRowBackgroundColors = false
    profilesTable.backgroundColor = .clear
    profilesTable.selectionHighlightStyle = .none
    profilesTable.allowsMultipleSelection = false
    profilesTable.allowsEmptySelection = true
    profilesTable.headerView = nil
    profilesTable.delegate = self
    profilesTable.dataSource = self
    profilesTable.target = self
    profilesTable.action = #selector(profileRowClicked)
    profilesTable.doubleAction = nil
    profilesTable.menu = profileContextMenu()
    profilesTable.intercellSpacing = NSSize(width: 0, height: 6)
    profilesTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    profilesTable.setAccessibilityLabel("Profiles")

    let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("profile"))
    col.title = "Profile"
    col.minWidth = 240
    col.width = 600
    col.resizingMask = .autoresizingMask
    profilesTable.addTableColumn(col)

    let scroll = NSScrollView()
    scroll.documentView = profilesTable
    scroll.hasVerticalScroller = true
    scroll.borderType = .noBorder
    scroll.drawsBackground = false
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 12
    scroll.autohidesScrollers = true

    profilesEmptyView = EmptyStateView(
      symbol: "list.bullet.rectangle",
      title: "No Profiles",
      message: "Add a server or import a share link to get started.",
      actionTitle: "Add Profile",
      target: self,
      action: #selector(addProfile)
    )
    profilesEmptyView.isHidden = true

    let stack = NSStackView(views: [header, scroll])
    stack.orientation = .vertical
    stack.alignment = .width
    stack.spacing = 14

    pane.addSubview(stack)
    pane.addSubview(profilesEmptyView)
    stack.translatesAutoresizingMaskIntoConstraints = false
    profilesEmptyView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: pane.topAnchor, constant: 8),
      stack.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: HomeTheme.margin),
      stack.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -HomeTheme.margin),
      stack.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -12),
      scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
      groupPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
      profilesEmptyView.topAnchor.constraint(equalTo: scroll.topAnchor),
      profilesEmptyView.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      profilesEmptyView.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      profilesEmptyView.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
    ])
    return pane
  }

  // MARK: More pane

  private func buildMorePane() -> NSView {
    let pane = NSView()
    logsPane = LogsViewController(onClose: { [weak self] in self?.popDetail() })
    // Force-load so `logView` exists before first `appendLog`.
    _ = logsPane.view

    let title = HomeTheme.label("More", style: .title1, weight: .bold)

    let connection = SettingsSectionView(header: "Connection", rows: [
      SettingsRowView(
        title: "Routing & rule-sets",
        subtitle: "Opens the route for the selected profile",
        symbol: "arrow.triangle.branch",
        target: self,
        action: #selector(showRouting)
      ),
      SettingsRowView(
        title: "Preferences",
        subtitle: "Default route and data paths",
        symbol: "gearshape",
        target: self,
        action: #selector(showPreferences)
      ),
    ])

    let tools = SettingsSectionView(header: "Tools", rows: [
      SettingsRowView(
        title: "Latency test",
        subtitle: "Selected profile",
        symbol: "timer",
        target: self,
        action: #selector(testLatencySelected)
      ),
      SettingsRowView(
        title: "Latency test (group)",
        subtitle: "All profiles in current group",
        symbol: "list.number",
        target: self,
        action: #selector(testLatencyGroup)
      ),
      SettingsRowView(
        title: "Test current path",
        subtitle: "Latency via active tunnel",
        symbol: "network",
        target: self,
        action: #selector(testCurrentPath)
      ),
      SettingsRowView(
        title: "Speed test",
        subtitle: "Selected profile · updates card",
        symbol: "gauge",
        target: self,
        action: #selector(testSpeedSelected)
      ),
      SettingsRowView(
        title: "Speed test (group)",
        subtitle: "All profiles in current group",
        symbol: "gauge.medium",
        target: self,
        action: #selector(testSpeedGroup)
      ),
      SettingsRowView(
        title: "Stop test",
        symbol: "stop.circle",
        target: self,
        action: #selector(stopTest),
        showsChevron: false
      ),
      SettingsRowView(
        title: "Diagnostics",
        subtitle: "Environment and tunnel health",
        symbol: "stethoscope",
        target: self,
        action: #selector(showDiagnostics)
      ),
    ])

    let library = SettingsSectionView(header: "Library", rows: [
      SettingsRowView(
        title: "Import share link…",
        symbol: "doc.on.clipboard",
        target: self,
        action: #selector(importShareLinkDialog)
      ),
      SettingsRowView(
        title: "Add group…",
        symbol: "folder.badge.plus",
        target: self,
        action: #selector(addGroup)
      ),
      SettingsRowView(
        title: "Rename group…",
        symbol: "pencil",
        target: self,
        action: #selector(renameGroup)
      ),
    ])

    let support = SettingsSectionView(header: "Support", rows: [
      SettingsRowView(
        title: "Logs",
        subtitle: "Host and tunnel messages",
        symbol: "text.alignleft",
        target: self,
        action: #selector(showLogs)
      ),
    ])

    title.setContentHuggingPriority(.defaultLow, for: .horizontal)

    let body = NSStackView(views: [title, connection, tools, library, support])
    body.orientation = .vertical
    body.alignment = .leading
    body.spacing = HomeTheme.sectionSpacing
    body.setCustomSpacing(18, after: title)
    body.translatesAutoresizingMaskIntoConstraints = false
    body.setContentHuggingPriority(.defaultLow, for: .horizontal)
    body.setHuggingPriority(.defaultLow, for: .horizontal)
    // Stretch sections to the stack width (do not rely on `.width` alignment alone).
    for section in [connection, tools, library, support] as [NSView] {
      section.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }
    title.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

    let scrollList = NSScrollView()
    scrollList.translatesAutoresizingMaskIntoConstraints = false
    // Pins document width to the clip view after `documentView` assignment (avoids the
    // trailing icon-only strip when Auto Layout collapses the scroll document).
    SettingsScrollLayout.install(content: body, in: scrollList)

    pane.addSubview(scrollList)
    NSLayoutConstraint.activate([
      scrollList.topAnchor.constraint(equalTo: pane.topAnchor),
      scrollList.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
      scrollList.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
      scrollList.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
    ])
    return pane
  }

  @objc private func showAddMenu(_ sender: NSButton) {
    let m = NSMenu()
    let new = m.addItem(withTitle: "New Profile…", action: #selector(addProfile), keyEquivalent: "")
    new.target = self
    let paste = m.addItem(withTitle: "Import from Clipboard…", action: #selector(importFromClipboard), keyEquivalent: "")
    paste.target = self
    m.addItem(.separator())
    let share = m.addItem(withTitle: "Import Share Link…", action: #selector(importShareLinkDialog), keyEquivalent: "")
    share.target = self
    m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
  }


  private func label(_ text: String, size: CGFloat, weight: NSFont.Weight) -> NSTextField {
    let f = NSTextField(labelWithString: text)
    f.font = .systemFont(ofSize: size, weight: weight)
    f.textColor = HomeTheme.primaryText
    f.lineBreakMode = .byTruncatingTail
    return f
  }

  // MARK: - Pane navigation

  @objc private func tabClicked(_ sender: NSButton) {
    guard presentedDetail == nil else { return }
    guard let pane = Pane(rawValue: sender.tag) else { return }
    showPane(pane)
  }

  @objc private func openProfilesPane() {
    popDetail()
    showPane(.profiles)
  }

  private func showPane(_ pane: Pane) {
    currentPane = pane
    let all: [(Pane, NSView)] = [
      (.home, homePane),
      (.profiles, profilesPane),
      (.more, morePane),
    ]
    for (candidate, view) in all {
      if candidate == pane {
        if view.superview !== paneStack {
          view.removeFromSuperview()
          paneStack.addSubview(view)
          view.translatesAutoresizingMaskIntoConstraints = false
          NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: paneStack.topAnchor),
            view.leadingAnchor.constraint(equalTo: paneStack.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: paneStack.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: paneStack.bottomAnchor),
          ])
        }
        view.isHidden = false
      } else {
        view.removeFromSuperview()
      }
    }
    for btn in tabButtons {
      let selected = btn.tag == pane.rawValue
      btn.isTabSelected = selected
    }
    if pane == .profiles {
      DispatchQueue.main.async { [weak self] in
        self?.profilesTable.sizeLastColumnToFit()
      }
    }
  }

  private func pushDetail(title: String, controller: NSViewController) {
    popDetail()
    presentedDetail = controller
    detailTitleLabel.stringValue = title

    let child = controller.view
    detailContentHost.subviews.forEach { $0.removeFromSuperview() }
    detailContentHost.addSubview(child)
    child.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      child.topAnchor.constraint(equalTo: detailContentHost.topAnchor),
      child.leadingAnchor.constraint(equalTo: detailContentHost.leadingAnchor),
      child.trailingAnchor.constraint(equalTo: detailContentHost.trailingAnchor),
      child.bottomAnchor.constraint(equalTo: detailContentHost.bottomAnchor),
    ])

    paneStack.isHidden = true
    tabBar.isHidden = true
    detailHost.isHidden = false
    // Tall detail panes must not grow the window past the Dock / menu bar.
    if let window {
      Self.clampWindowToVisibleFrame(window)
    }
  }

  @objc private func popDetail() {
    guard presentedDetail != nil || !detailHost.isHidden else { return }
    detailContentHost.subviews.forEach { $0.removeFromSuperview() }
    presentedDetail = nil
    profileEditor = nil
    routingPane = nil
    preferencesPane = nil
    diagnosticsPane = nil
    detailHost.isHidden = true
    paneStack.isHidden = false
    tabBar.isHidden = false
  }

  // MARK: - Overflow / routing menus

  @objc private func showOverflowMenu(_ sender: NSButton) {
    let menu = NSMenu()
    addProfileMenuItems(to: menu)
    menu.addItem(.separator())
    let routing = menu.addItem(withTitle: "Routing & rule-sets", action: #selector(showRouting), keyEquivalent: "r")
    routing.keyEquivalentModifierMask = [.command]
    routing.target = self
    let prefs = menu.addItem(withTitle: "Preferences…", action: #selector(showPreferences), keyEquivalent: ",")
    prefs.target = self
    let diag = menu.addItem(withTitle: "Diagnostics…", action: #selector(showDiagnostics), keyEquivalent: "d")
    diag.keyEquivalentModifierMask = [.command, .shift]
    diag.target = self
    menu.addItem(.separator())
    let logs = menu.addItem(withTitle: "Logs", action: #selector(showLogs), keyEquivalent: "l")
    logs.keyEquivalentModifierMask = [.command]
    logs.target = self
    let point = NSPoint(x: 0, y: sender.bounds.height + 4)
    menu.popUp(positioning: nil, at: point, in: sender)
  }

  private func profileContextMenu() -> NSMenu {
    let m = NSMenu()
    m.delegate = self
    addProfileMenuItems(to: m)
    return m
  }

  private func addProfileMenuItems(to m: NSMenu) {
    let add = m.addItem(withTitle: "Add Profile…", action: #selector(addProfile), keyEquivalent: "n")
    add.keyEquivalentModifierMask = [.command]
    add.target = self
    let edit = m.addItem(withTitle: "Edit Profile…", action: #selector(editProfile), keyEquivalent: "e")
    edit.keyEquivalentModifierMask = [.command]
    edit.target = self
    let del = m.addItem(withTitle: "Delete Profile", action: #selector(deleteProfile), keyEquivalent: "")
    del.target = self
    m.addItem(.separator())
    let paste = m.addItem(withTitle: "Import from Clipboard…", action: #selector(importFromClipboard), keyEquivalent: "v")
    paste.keyEquivalentModifierMask = [.command, .shift]
    paste.target = self
    let importDlg = m.addItem(withTitle: "Import Share Link…", action: #selector(importShareLinkDialog), keyEquivalent: "")
    importDlg.target = self
    m.addItem(.separator())
    let latency = m.addItem(withTitle: "Latency Test", action: #selector(testLatencySelected), keyEquivalent: "")
    latency.target = self
    let speed = m.addItem(withTitle: "Speed Test", action: #selector(testSpeedSelected), keyEquivalent: "")
    speed.target = self
    m.addItem(.separator())
    let addGroup = m.addItem(withTitle: "Add Group…", action: #selector(addGroup), keyEquivalent: "")
    addGroup.target = self
    let renameGroup = m.addItem(withTitle: "Rename Group…", action: #selector(renameGroup), keyEquivalent: "")
    renameGroup.target = self
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    if menu === profilesTable.menu {
      let row = profilesTable.clickedRow
      if row >= 0 {
        activateProfileAtRow(row)
      }
      return
    }
    guard menu === routingNSMenu else { return }
    rebuildRoutingMenu(menu)
  }

  private func rebuildRoutingMenu(_ m: NSMenu) {
    let pullDownTitle = m.items.first?.title ?? "Routing"
    m.removeAllItems()
    m.addItem(NSMenuItem(title: pullDownTitle, action: nil, keyEquivalent: ""))

    let open = m.addItem(withTitle: "Manage Routes…", action: #selector(showRouting), keyEquivalent: "r")
    open.keyEquivalentModifierMask = [.command]
    open.target = self
    m.addItem(.separator())

    let targetRoute = store.effectiveRouteForActiveProfile
    let targetName = targetRoute?.name ?? "Default"
    let usage = targetRoute.map {
      store.routeUsageSummary(for: $0.id, highlighting: store.selectedProfile)
    } ?? ""
    let headerTitle = usage.isEmpty
      ? "Rule-sets → route “\(targetName)”"
      : "Rule-sets → “\(targetName)” (\(usage))"
    let header = m.addItem(withTitle: headerTitle, action: nil, keyEquivalent: "")
    header.isEnabled = false

    for section in RuleSetAutoRoute.menuSections {
      m.addItem(.separator())
      let sectionHeader = m.addItem(withTitle: section.title, action: nil, keyEquivalent: "")
      sectionHeader.isEnabled = false
      for tag in section.tags {
        guard let item = store.ruleSets.first(where: { $0.tag == tag }) else { continue }
        let status = (item.enabled && !item.isDownloaded) ? " ⬇" : ""
        let menuItem = m.addItem(
          withTitle: "\(tag)\(status)",
          action: #selector(toggleRuleSetFromMenu(_:)),
          keyEquivalent: ""
        )
        menuItem.target = self
        menuItem.state = item.enabled ? .on : .off
        menuItem.representedObject = item.id
      }
    }

    m.addItem(.separator())
    let refresh = m.addItem(
      withTitle: "Refresh Enabled Rule-sets…",
      action: #selector(refreshEnabledRuleSetsFromMenu),
      keyEquivalent: ""
    )
    refresh.target = self
  }

  @objc private func toggleRuleSetFromMenu(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? Int,
          let item = store.ruleSets.first(where: { $0.id == id })
    else { return }
    let enable = !item.enabled
    let targetRoute = store.effectiveRouteForActiveProfile
    do {
      let result = try store.setRuleSetEnabled(
        id: id,
        enabled: enable,
        syncOntoRouteID: targetRoute?.id
      )
      let tag = item.tag
      let routeNote = result.targetRoute.map { " on “\($0.name)” (id: \($0.id))" } ?? ""
      appendLog(
        "Rule-set \(tag) → \(enable ? "enabled" : "disabled")"
          + (result.rulesChanged ? "; [auto] rules written\(routeNote)" : routeNote)
      )
      if enable {
        store.downloadRuleSet(id: id, log: { [weak self] line in self?.appendLog(line) }) { [weak self] result in
          if case .failure(let error) = result {
            self?.appendLog("Rule-set \(tag) download failed: \(error.localizedDescription)")
          }
          self?.promptReconnectIfNeeded(reason: "Rule-set \(tag) updated")
        }
      } else {
        promptReconnectIfNeeded(reason: "Rule-set \(tag) updated")
      }
      if let menu = routingNSMenu {
        rebuildRoutingMenu(menu)
      }
    } catch {
      appendLog("Rule-set toggle failed: \(error.localizedDescription)")
    }
  }

  @objc private func refreshEnabledRuleSetsFromMenu() {
    store.downloadEnabledRuleSets(log: { [weak self] line in self?.appendLog(line) }) { [weak self] in
      self?.appendLog("Enabled rule-sets refresh finished")
      self?.promptReconnectIfNeeded(reason: "Rule-sets refreshed")
    }
  }

  private func promptReconnectIfNeeded(reason: String) {
    let connected = isConnectedLike && vpnStatus != .disconnected && vpnStatus != .invalid
    guard connected else { return }
    let alert = NSAlert()
    alert.messageText = "Reconnect to apply routing"
    alert.informativeText = "\(reason).\n\nThe tunnel is using the config from the last Start. Stop and Start again to apply rule-set / route changes."
    alert.addButton(withTitle: "Stop & Start")
    alert.addButton(withTitle: "Later")
    let response = alert.runModal()
    if response == .alertFirstButtonReturn {
      stopFromUI()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
        self?.startFromUI()
      }
    } else {
      appendLog("\(reason) — reconnect later (Stop → Start) to apply")
    }
  }

  // MARK: - Data

  private func reloadGroups() {
    groupPopup.removeAllItems()
    for group in store.groups {
      groupPopup.addItem(withTitle: group.name)
      groupPopup.lastItem?.tag = group.id
    }
    if let item = groupPopup.itemArray.first(where: { $0.tag == store.selectedGroupID }) {
      groupPopup.select(item)
    }
    profilesTable.reloadData()
    selectStoredProfileRow()
    let count = store.profiles(inGroup: store.selectedGroupID).count
    profilesEmptyView.isHidden = count > 0
    profilesTable.isHidden = count == 0
  }

  @objc private func groupPopupChanged() {
    let id = groupPopup.selectedTag()
    store.selectGroup(id)
    profilesTable.reloadData()
    selectStoredProfileRow()
    refreshSelectionUI()
    let count = store.profiles(inGroup: store.selectedGroupID).count
    profilesEmptyView.isHidden = count > 0
    profilesTable.isHidden = count == 0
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
    guard let statusTitleLabel, let profileCardButton else { return }
    let profile = store.selectedProfile
    if let profile {
      profileCardButton.configure(
        name: profile.name,
        detail: "\(profile.typeLabel) · \(profile.address)",
        route: "Route: \(store.routeBindingLabel(for: profile))"
      )
    } else {
      profileCardButton.configure(
        name: "No profile",
        detail: "Add or import a server",
        route: ""
      )
    }
    if let ms = profile?.latencyMs {
      let latency = LatencyDisplay.text(ms)
      if let speedText = homeSpeedText(for: profile) {
        latencyLabel.stringValue = "\(latency) · \(speedText)"
      } else {
        latencyLabel.stringValue = latency
      }
      latencyLabel.textColor = LatencyDisplay.color(ms)
    } else if let speedText = homeSpeedText(for: profile) {
      latencyLabel.stringValue = speedText
      latencyLabel.textColor = SpeedDisplay.color(
        download: profile?.speedMbps,
        upload: profile?.speedUploadMbps
      )
    } else {
      latencyLabel.stringValue = profile == nil ? " " : "Latency —"
      latencyLabel.textColor = HomeTheme.tertiaryText
    }
    updateRunningLabel()
    updateStartStopAppearance()
    refreshProtectionUI()
  }

  /// Одна строка про защиту: поднят ли туннель и включён ли киллсвитч.
  private func refreshProtectionUI() {
    guard let protectionLabel else { return }
    TunnelHost.isKillSwitchEnabled { [weak self] enabled in
      guard let self else { return }
      self.killSwitchEnabled = enabled
      self.renderProtectionLabel()
    }
  }

  private func renderProtectionLabel() {
    guard let protectionLabel else { return }
    if isTunnelUp {
      if killSwitchEnabled {
        protectionLabel.stringValue = "Protected · kill switch on"
        protectionLabel.textColor = HomeTheme.accent
      } else {
        protectionLabel.stringValue = "Tunnel up · kill switch off"
        protectionLabel.textColor = NSColor.systemOrange
      }
    } else {
      protectionLabel.stringValue = "Not protected"
      protectionLabel.textColor = HomeTheme.tertiaryText
    }
  }

  /// Фактический выход: запрос идёт через системный маршрут, то есть через туннель.
  @objc private func checkExitTapped() {
    checkExitButton.isEnabled = false
    protectionLabel.stringValue = "Checking exit…"
    protectionLabel.textColor = HomeTheme.secondaryText

    // ipinfo.io: у ifconfig.co база устарела и отдавала «Ukraine» для испанского IP.
    var request = URLRequest(url: URL(string: "https://ipinfo.io/json")!)
    request.timeoutInterval = 12
    URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
      var message = "Exit: unknown"
      var color = NSColor.systemOrange
      if let data,
         let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        let ip = object["ip"] as? String ?? "?"
        let country = object["country"] as? String ?? "?"
        let city = object["city"] as? String ?? ""
        message = city.isEmpty ? "Exit: \(country) · \(ip)" : "Exit: \(country) · \(city) · \(ip)"
        color = self?.isTunnelUp == true ? HomeTheme.accent : NSColor.systemRed
      } else if error != nil {
        message = "Exit: no answer"
        color = NSColor.systemRed
      }
      DispatchQueue.main.async {
        self?.protectionLabel.stringValue = message
        self?.protectionLabel.textColor = color
        self?.checkExitButton.isEnabled = true
      }
    }.resume()
  }

  /// Туннель поднят и держит статус (не «Disconnected»/«Invalid»).
  private var isTunnelUp: Bool {
    isConnectedLike && vpnStatus != .disconnected && vpnStatus != .invalid
  }

  private func homeSpeedText(for profile: VPNProfile?) -> String? {
    guard let profile else { return nil }
    if speedTestingProfileIDs.contains(profile.id) {
      let phase = liveSpeedPhase[profile.id] ?? .download
      return SpeedDisplay.testingText(
        phase: phase,
        liveMbps: liveSpeedMbps[profile.id] ?? 0,
        completedDownloadMbps: liveSpeedDownloadMbps[profile.id]
      )
    }
    // Скорость прошлого замера не выдаём за текущую, пока туннель не поднят.
    guard isTunnelUp else { return nil }
    let text = SpeedDisplay.text(download: profile.speedMbps, upload: profile.speedUploadMbps)
    return text == "—" ? nil : text
  }

  private func updateRunningLabel() {
    guard let statusTitleLabel, let statusSubtitleLabel else { return }
    let name = store.selectedProfile?.name ?? "—"
    // Prefer wrapping over mid-string truncation for connection status.
    statusTitleLabel.toolTip = nil
    statusSubtitleLabel.toolTip = name == "—" ? nil : name

    switch vpnStatus {
    case .connected:
      statusTitleLabel.stringValue = "Connected"
      statusSubtitleLabel.stringValue = name
      statusTitleLabel.textColor = HomeTheme.accent
      statusTitleLabel.setAccessibilityLabel("Status: Connected")
      statusSubtitleLabel.setAccessibilityLabel("Profile: \(name)")
    case .connecting, .reasserting:
      statusTitleLabel.stringValue = "Connecting…"
      statusSubtitleLabel.stringValue = name
      statusTitleLabel.textColor = HomeTheme.primaryText
      statusTitleLabel.setAccessibilityLabel("Status: Connecting")
    case .disconnecting:
      statusTitleLabel.stringValue = "Disconnecting…"
      statusSubtitleLabel.stringValue = name
      statusTitleLabel.textColor = HomeTheme.primaryText
      statusTitleLabel.setAccessibilityLabel("Status: Disconnecting")
    default:
      if isStarting {
        statusTitleLabel.stringValue = "Connecting…"
        statusSubtitleLabel.stringValue = name
        statusTitleLabel.setAccessibilityLabel("Status: Connecting")
      } else {
        statusTitleLabel.stringValue = "Disconnected"
        statusSubtitleLabel.stringValue = store.selectedProfile == nil
          ? "Choose a profile to connect"
          : "Click Connect to start"
        statusTitleLabel.setAccessibilityLabel("Status: Disconnected")
      }
      statusTitleLabel.textColor = HomeTheme.primaryText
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
    guard let connectButton else { return }
    let running = isConnectedLike && !isStopping
    if isStarting || isStopping {
      connectButton.setMode(.busy, enabled: true)
    } else if running {
      connectButton.setMode(.stop, enabled: true)
    } else {
      connectButton.setMode(.connect, enabled: store.selectedProfile != nil)
    }
  }

  // MARK: - Public API for AppDelegate / tray

  func showMainWindow() {
    guard let window else { return }
    Self.applyResizeLimits(to: window, minimum: Self.preferredMinimumSize)
    if window.frame.width < 480 || window.frame.height < 400 {
      Self.placeMainWindow(
        window,
        defaultSize: Self.preferredDefaultSize,
        minimumSize: Self.preferredMinimumSize
      )
    } else {
      Self.clampWindowToVisibleFrame(window)
    }
    window.collectionBehavior.insert(.moveToActiveSpace)
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
    NSApp.activate(ignoringOtherApps: true)
    Self.verifyWidthResizeIfNeeded(window)
  }

  /// Optional stderr proof: `TIME2VPN_VERIFY_RESIZE=1` — checks width via `setFrame`.
  private static var didVerifyWidthResize = false
  private static func verifyWidthResizeIfNeeded(_ window: NSWindow) {
    guard !didVerifyWidthResize else { return }
    guard ProcessInfo.processInfo.environment["TIME2VPN_VERIFY_RESIZE"] == "1" else { return }
    didVerifyWidthResize = true
    DispatchQueue.main.async {
      let original = window.frame
      var grown = original
      grown.size.width = max(original.width + 180, 900)
      window.setFrame(grown, display: true)
      let afterGrow = window.frame
      var shrunk = afterGrow
      shrunk.size.width = 560
      window.setFrame(shrunk, display: true)
      let afterShrink = window.frame
      window.setFrame(original, display: true)
      let resizable = window.styleMask.contains(.resizable)
      fputs(
        "[Time2VPN] width-resize check: resizable=\(resizable) min=\(window.minSize) maxW=\(window.maxSize.width) grow \(original.width)→\(afterGrow.width) shrink→\(afterShrink.width)\n",
        stderr
      )
      fflush(stderr)
    }
  }

  func appendLog(_ line: String) {
    guard let logsPane else { return }
    let stamp = Self.timeFormatter.string(from: Date())
    let text = "[\(stamp)] \(line)\n"
    logsPane.appendLine(NSAttributedString(string: text, attributes: [
      .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
      .foregroundColor: HomeTheme.logText,
    ]))
  }

  func applyVPNStatus(_ status: NEVPNStatus) {
    vpnStatus = status
    isStarting = false
    if status == .disconnected || status == .invalid {
      isStopping = false
    }
    if status == .connected {
      isStopping = false
      startTunnelLogTail()
    }
    if status == .disconnected || status == .invalid {
      stopTunnelLogTail()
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
    diagnosticsPane?.updateVPNStatus(status)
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
      showPane(.profiles)
      return
    }
    guard !isConnectedLike || vpnStatus == .disconnected || vpnStatus == .invalid else { return }
    isStarting = true
    isStopping = false
    prepareFreshTunnelLogSession()
    updateStartStopAppearance()
    updateRunningLabel()
    let profile = store.selectedProfile!
    appendLog("Start requested → \(profile.name) (id: \(profile.id))")

    let configJSON: String
    do {
      configJSON = try store.exportActiveConfig()
      let route = store.effectiveRouteForActiveProfile
      let referenced = store.ruleSetsReferenced(by: route)
      let downloaded = referenced.filter(\.isDownloaded).count
      let autoRules = route?.rules.filter { $0.name.hasPrefix(RuleSetAutoRoute.managedPrefix) } ?? []
      let ruleSetRefs = route?.rules.flatMap(\.ruleSet) ?? []
      let binding = profile.routeProfileID == nil ? "default" : "bound"
      appendLog("Wrote active-config.json (\(configJSON.utf8.count) bytes), profile=\(profile.name) (id: \(profile.id)), route=\(route?.name ?? "?") (\(binding)), rule-sets=\(referenced.count) referenced (\(downloaded) local), auto-rules=\(autoRules.count), rule_set refs=\(Set(ruleSetRefs).sorted().joined(separator: ","))")
    } catch {
      isStarting = false
      appendLog("Config build error: \(error.localizedDescription)")
      updateStartStopAppearance()
      updateRunningLabel()
      return
    }

    TunnelHost.startVPN(configJSON: configJSON) { [weak self] error in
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

  @objc private func profileRowClicked() {
    // Don't activate the row when the click targeted the inline Routing popup.
    if let event = NSApp.currentEvent {
      let local = profilesTable.convert(event.locationInWindow, from: nil)
      var hit: NSView? = profilesTable.hitTest(local)
      while let view = hit {
        if view is NSPopUpButton { return }
        hit = view.superview
      }
    }
    activateProfileAtRow(profilesTable.clickedRow)
  }

  @objc private func showLogs() {
    pushDetail(title: "Logs", controller: logsPane)
  }

  @objc private func showPreferences() {
    let pane = PreferencesViewController(
      onChanged: { [weak self] in
        self?.appendLog("Default route → \(self?.store.selectedRoute?.name ?? "?")")
        self?.profilesTable.reloadData()
        self?.refreshSelectionUI()
      },
      onClose: { [weak self] in self?.popDetail() }
    )
    preferencesPane = pane
    pushDetail(title: "Preferences", controller: pane)
  }

  @objc private func showRouting() {
    let pane = RoutingViewController(
      onChanged: { [weak self] in
        guard let self else { return }
        let effective = self.store.effectiveRouteForActiveProfile?.name ?? "?"
        self.appendLog("Routes updated; app default=\(self.store.selectedRoute?.name ?? "?"), active profile route=\(effective)")
        self.reloadGroups()
        self.refreshSelectionUI()
        self.promptReconnectIfNeeded(reason: "Routes updated")
      },
      onLog: { [weak self] line in
        self?.appendLog(line)
      },
      onClose: { [weak self] in self?.popDetail() }
    )
    routingPane = pane
    pushDetail(title: "Routing & rule-sets", controller: pane)
  }

  @objc private func addProfile() {
    let gid = store.selectedGroupID
    let editor = ProfileEditorViewController(mode: .add(groupID: gid), onSave: { [weak self] profile in
      guard let self else { return }
      do {
        let saved = try self.store.saveProfile(profile)
        self.reloadGroups()
        self.refreshSelectionUI()
        self.appendLog("Added profile \(saved.name) (\(saved.typeLabel))")
        self.showPane(.profiles)
      } catch {
        self.appendLog("Add profile failed: \(error.localizedDescription)")
      }
    }, onClose: { [weak self] in self?.popDetail() })
    profileEditor = editor
    pushDetail(title: editor.navigationTitle, controller: editor)
  }

  @objc private func editProfile() {
    guard let profile = store.selectedProfile else {
      appendLog("Select a profile to edit.")
      showPane(.profiles)
      return
    }
    let editor = ProfileEditorViewController(mode: .edit(profile), onSave: { [weak self] updated in
      guard let self else { return }
      do {
        let saved = try self.store.saveProfile(updated)
        self.reloadGroups()
        self.refreshSelectionUI()
        self.appendLog("Updated profile \(saved.name)")
      } catch {
        self.appendLog("Edit profile failed: \(error.localizedDescription)")
      }
    }, onClose: { [weak self] in self?.popDetail() })
    profileEditor = editor
    pushDetail(title: editor.navigationTitle, controller: editor)
  }

  @objc private func deleteProfile() {
    guard let profile = store.selectedProfile else { return }
    let alert = NSAlert()
    alert.messageText = "Delete profile?"
    alert.informativeText = "Delete \"\(profile.name)\"? This cannot be undone."
    alert.alertStyle = .warning
    alert.addButton(withTitle: "Delete")
    alert.addButton(withTitle: "Cancel")
    alert.buttons.first?.hasDestructiveAction = true
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do {
      try store.deleteProfile(id: profile.id)
      reloadGroups()
      refreshSelectionUI()
      appendLog("Deleted profile \(profile.name)")
    } catch {
      appendLog("Delete failed: \(error.localizedDescription)")
    }
  }

  @objc private func importFromClipboard() {
    guard let text = NSPasteboard.general.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      appendLog("Clipboard is empty.")
      return
    }
    do {
      let count = try store.importShareLinks(text)
      reloadGroups()
      refreshSelectionUI()
      appendLog("Imported \(count) profile(s) from clipboard")
      showPane(.profiles)
    } catch {
      appendLog("Import failed: \(error.localizedDescription)")
    }
  }

  @objc private func importShareLinkDialog() {
    let alert = NSAlert()
    alert.messageText = "Import share link"
    alert.informativeText = "Paste one or more URIs (ss://, vmess://, vless://, trojan://, hy2://, socks://)."
    alert.addButton(withTitle: "Import")
    alert.addButton(withTitle: "Cancel")
    let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 72))
    input.stringValue = NSPasteboard.general.string(forType: .string) ?? ""
    alert.accessoryView = input
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do {
      let count = try store.importShareLinks(input.stringValue)
      reloadGroups()
      refreshSelectionUI()
      appendLog("Imported \(count) profile(s)")
      showPane(.profiles)
    } catch {
      appendLog("Import failed: \(error.localizedDescription)")
    }
  }

  @objc private func addGroup() {
    let alert = NSAlert()
    alert.messageText = "New group"
    alert.addButton(withTitle: "Create")
    alert.addButton(withTitle: "Cancel")
    let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
    input.placeholderString = "Group name"
    alert.accessoryView = input
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    do {
      _ = try store.addGroup(name: name)
      reloadGroups()
      appendLog("Added group \(name)")
      showPane(.profiles)
    } catch {
      appendLog("Add group failed: \(error.localizedDescription)")
    }
  }

  @objc private func renameGroup() {
    guard let group = store.selectedGroup else { return }
    let alert = NSAlert()
    alert.messageText = "Rename group"
    alert.addButton(withTitle: "Rename")
    alert.addButton(withTitle: "Cancel")
    let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
    input.stringValue = group.name
    alert.accessoryView = input
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    do {
      try store.renameGroup(id: group.id, name: name)
      reloadGroups()
      appendLog("Renamed group → \(name)")
    } catch {
      appendLog("Rename group failed: \(error.localizedDescription)")
    }
  }

  // MARK: - Testing / diagnostics

  @objc private func testLatencySelected() {
    guard let profile = store.selectedProfile else {
      appendLog("Select a profile for latency test.")
      showPane(.profiles)
      return
    }
    runLatencyTest(profiles: [profile], label: profile.name)
  }

  @objc private func testLatencyGroup() {
    let list = store.profiles(inGroup: store.selectedGroupID)
    guard !list.isEmpty else {
      appendLog("No profiles in group.")
      return
    }
    runLatencyTest(profiles: list, label: store.selectedGroup?.name ?? "group")
  }

  private func runLatencyTest(profiles: [VPNProfile], label: String) {
    if TestSession.shared.isRunning {
      appendLog("Another test is already running.")
      return
    }
    appendLog("Latency test started (\(label), \(profiles.count) profile(s))…")
    TestSession.shared.runURLTest(
      profiles: profiles,
      onProgress: { [weak self] index, total, profile, ms in
        guard let self else { return }
        let text = LatencyDisplay.text(ms)
        do {
          try self.store.updateLatency(profileID: profile.id, ms: ms > 0 ? ms : -1)
        } catch {
          self.appendLog("Latency save failed for \(profile.name): \(error.localizedDescription)")
        }
        self.profilesTable.reloadData()
        if self.store.selectedProfileID == profile.id {
          self.refreshSelectionUI()
        }
        self.appendLog("Latency [\(index)/\(total)] \(profile.name): \(text)")
      },
      onFinished: { [weak self] cancelled in
        self?.appendLog(cancelled ? "Latency test cancelled." : "Latency test finished.")
      }
    )
  }

  @objc private func testCurrentPath() {
    if TestSession.shared.isRunning {
      appendLog("Another test is already running.")
      return
    }
    appendLog("Testing current path (\(TestDefaults.latencyURL))…")
    TestSession.shared.runCurrentURLTest(
      onResult: { [weak self] ms in
        guard let self else { return }
        let text = LatencyDisplay.text(ms)
        self.latencyLabel.stringValue = text
        self.latencyLabel.textColor = LatencyDisplay.color(ms)
        self.appendLog("Current path latency: \(text)")
      },
      onFinished: { [weak self] cancelled in
        if cancelled { self?.appendLog("Current path test cancelled.") }
      }
    )
  }

  @objc private func testSpeedSelected() {
    guard let profile = store.selectedProfile else {
      showPane(.profiles)
      return
    }
    runSpeedTest(profiles: [profile], label: profile.name)
  }

  @objc private func testSpeedGroup() {
    let list = store.profiles(inGroup: store.selectedGroupID)
    guard !list.isEmpty else { return }
    runSpeedTest(profiles: list, label: store.selectedGroup?.name ?? "group")
  }

  private func runSpeedTest(profiles: [VPNProfile], label: String) {
    if TestSession.shared.isRunning { return }
    showPane(.profiles)
    TestSession.shared.runSpeedTests(
      profiles: profiles,
      onProfileStart: { [weak self] profile in
        guard let self else { return }
        self.speedTestingProfileIDs.insert(profile.id)
        self.liveSpeedMbps[profile.id] = nil
        self.liveSpeedPhase[profile.id] = .download
        self.liveSpeedDownloadMbps[profile.id] = nil
        self.profilesTable.reloadData()
        if self.store.selectedProfileID == profile.id {
          self.refreshSelectionUI()
        }
      },
      onLiveProgress: { [weak self] profile, phase, mbps, _, completedDownload in
        guard let self else { return }
        self.liveSpeedPhase[profile.id] = phase
        self.liveSpeedMbps[profile.id] = mbps
        if let completedDownload {
          self.liveSpeedDownloadMbps[profile.id] = completedDownload
        }
        let now = Date()
        guard now.timeIntervalSince(self.lastSpeedUIRefresh) >= 0.25 else { return }
        self.lastSpeedUIRefresh = now
        self.profilesTable.reloadData()
        if self.store.selectedProfileID == profile.id {
          self.refreshSelectionUI()
        }
      },
      onProfileFinished: { [weak self] _, _, profile, result in
        guard let self else { return }
        self.speedTestingProfileIDs.remove(profile.id)
        self.liveSpeedMbps[profile.id] = nil
        self.liveSpeedPhase[profile.id] = nil
        self.liveSpeedDownloadMbps[profile.id] = nil
        let download = result.download.persistedMbps
        let upload = result.upload.persistedMbps
        if download != nil || upload != nil {
          do {
            try self.store.updateSpeed(
              profileID: profile.id,
              downloadMbps: download,
              uploadMbps: upload
            )
          } catch {
            self.appendLog("Speed save failed for \(profile.name): \(error.localizedDescription)")
          }
        }
        self.profilesTable.reloadData()
        if self.store.selectedProfileID == profile.id {
          self.refreshSelectionUI()
        }
        // Quiet single line — Profiles cards are the primary surface.
        self.appendLog("Speed \(profile.name): \(result.displayLine)")
      },
      onFinished: { [weak self] cancelled in
        guard let self else { return }
        self.speedTestingProfileIDs.removeAll()
        self.liveSpeedMbps.removeAll()
        self.liveSpeedPhase.removeAll()
        self.liveSpeedDownloadMbps.removeAll()
        self.profilesTable.reloadData()
        self.refreshSelectionUI()
        if cancelled {
          self.appendLog("Speed test cancelled (\(label)).")
        }
      }
    )
  }

  @objc private func stopTest() {
    TestSession.shared.requestStop()
  }

  @objc private func showDiagnostics() {
    let pane = DiagnosticsViewController(
      vpnStatus: vpnStatus,
      onLog: { [weak self] line in self?.appendLog(line) },
      onClose: { [weak self] in self?.popDetail() }
    )
    pane.updateVPNStatus(vpnStatus)
    diagnosticsPane = pane
    pushDetail(title: "Diagnostics", controller: pane)
  }

  private func prepareFreshTunnelLogSession() {
    tunnelLogTimer?.invalidate()
    tunnelLogTimer = nil
    tunnelLogOffset = SharedTunnelLog.clear()
    logsPane?.clear()
  }

  private func startTunnelLogTail() {
    let size = (try? FileManager.default.attributesOfItem(atPath: SharedTunnelLog.logURL().path)[.size] as? UInt64) ?? 0
    tunnelLogOffset = size
    tunnelLogTimer?.invalidate()
    tunnelLogTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      self?.pollTunnelLog()
    }
    pollTunnelLog()
    appendLog("Tailing tunnel log at \(SharedTunnelLog.logURL().path)")
  }

  private func stopTunnelLogTail() {
    tunnelLogTimer?.invalidate()
    tunnelLogTimer = nil
    pollTunnelLog()
  }

  private func pollTunnelLog() {
    let chunk = SharedTunnelLog.readTail(since: &tunnelLogOffset)
    guard !chunk.isEmpty else { return }
    for line in chunk.split(whereSeparator: \.isNewline) {
      let text = String(line)
      guard !text.isEmpty else { continue }
      appendLog("tunnel: \(text)")
    }
  }

  func openPreferencesFromAppMenu() {
    showPreferences()
  }

  // MARK: - NSTableView

  func numberOfRows(in tableView: NSTableView) -> Int {
    store.profiles(inGroup: store.selectedGroupID).count
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let list = store.profiles(inGroup: store.selectedGroupID)
    guard row < list.count else { return nil }
    let p = list[row]
    let isActive = p.id == store.selectedProfileID

    let id = NSUserInterfaceItemIdentifier("profileRow")
    let cell = tableView.makeView(withIdentifier: id, owner: self) as? ProfileRowView
      ?? ProfileRowView(identifier: id)
    cell.configure(
      name: p.name,
      detail: "\(p.typeLabel) · \(p.address)",
      latency: p.latencyMs.map(LatencyDisplay.text) ?? "—",
      latencyColor: LatencyDisplay.color(p.latencyMs),
      speed: speedText(for: p),
      speedColor: speedColor(for: p),
      isActive: isActive,
      routeProfileID: p.routeProfileID,
      routes: store.routeProfiles.map { ($0.id, $0.name) },
      defaultRouteName: store.selectedRoute?.name ?? "—",
      onRouteChanged: { [weak self] routeID in
        self?.applyRouteBinding(profileID: p.id, routeProfileID: routeID)
      }
    )
    return cell
  }

  private func speedText(for profile: VPNProfile) -> String {
    if speedTestingProfileIDs.contains(profile.id) {
      let phase = liveSpeedPhase[profile.id] ?? .download
      return SpeedDisplay.testingText(
        phase: phase,
        liveMbps: liveSpeedMbps[profile.id] ?? 0,
        completedDownloadMbps: liveSpeedDownloadMbps[profile.id]
      )
    }
    // В списке профилей показываем результат последнего замера — это метрика сервера.
    return SpeedDisplay.text(download: profile.speedMbps, upload: profile.speedUploadMbps)
  }

  private func speedColor(for profile: VPNProfile) -> NSColor {
    if speedTestingProfileIDs.contains(profile.id) {
      return HomeTheme.tertiaryText
    }
    return SpeedDisplay.color(download: profile.speedMbps, upload: profile.speedUploadMbps)
  }

  private func applyRouteBinding(profileID: Int, routeProfileID: Int?) {
    do {
      try store.setRouteBinding(profileID: profileID, routeProfileID: routeProfileID)
      let name = store.profiles[profileID]?.name ?? "?"
      let label = store.profiles[profileID].map { store.routeBindingLabel(for: $0) } ?? "?"
      appendLog("Profile \(name) routing → \(label)")
      profilesTable.reloadData()
      refreshSelectionUI()
      if profileID == store.selectedProfileID {
        promptReconnectIfNeeded(reason: "Profile routing changed")
      }
    } catch {
      appendLog("Route binding failed: \(error.localizedDescription)")
      profilesTable.reloadData()
    }
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    // Selection highlight is disabled; activation is driven by `profileRowClicked`.
  }

  private func activateProfileAtRow(_ row: Int) {
    let list = store.profiles(inGroup: store.selectedGroupID)
    guard row >= 0, row < list.count else { return }

    let selected = list[row]
    let connected = isConnectedLike && vpnStatus != .disconnected && vpnStatus != .invalid
    if connected, store.selectedProfileID != selected.id {
      let alert = NSAlert()
      alert.messageText = "Stop VPN to switch profile"
      alert.informativeText = "You can change the active profile after stopping."
      alert.addButton(withTitle: "OK")
      alert.runModal()
      return
    }

    guard store.selectedProfileID != selected.id else {
      // Re-apply active styling if the row was already active.
      profilesTable.reloadData()
      refreshSelectionUI()
      return
    }

    store.selectProfile(selected.id)
    refreshSelectionUI()
    profilesTable.reloadData()
    appendLog("Active profile → \(selected.name)")
  }

  // MARK: - Window

  func windowDidResize(_ notification: Notification) {
    if currentPane == .profiles {
      profilesTable.sizeLastColumnToFit()
    }
  }

  func windowDidChangeScreen(_ notification: Notification) {
    guard let window else { return }
    Self.clampWindowToVisibleFrame(window)
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard let window else { return }
    Self.clampWindowToVisibleFrame(window)
  }

  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    let visible = Self.visibleWorkArea(for: sender)
    return NSSize(
      width: min(frameSize.width, visible.width),
      height: min(frameSize.height, visible.height)
    )
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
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

// MARK: - Profile row

private final class ProfileRowView: NSTableCellView {
  private let nameField = HomeTheme.label("", style: .body, weight: .semibold)
  private let detailField = HomeTheme.label("", style: .caption1)
  private let latencyField = NSTextField(labelWithString: "")
  private let speedField = NSTextField(labelWithString: "")
  private let routeCaption = HomeTheme.label("Routing", style: .caption1, weight: .medium)
  private let routePopup = NSPopUpButton(frame: .zero, pullsDown: false)
  private let card = NSView()
  private var onRouteChanged: ((Int?) -> Void)?
  private var isConfiguring = false
  private var column = NSStackView()

  init(identifier: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    self.identifier = identifier

    card.wantsLayer = true
    card.layer?.cornerRadius = 12
    card.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.elevatedBackground)
    card.layer?.borderWidth = 1
    card.layer?.borderColor = HomeTheme.cgColor(HomeTheme.border)

    // Одна строка + обрезка по хвосту: иначе длинные имена переносились
    // на вторую строку и карточки становились разной высоты.
    nameField.lineBreakMode = .byTruncatingTail
    nameField.maximumNumberOfLines = 1
    nameField.cell?.wraps = false
    nameField.cell?.isScrollable = false
    nameField.alignment = .left
    nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
    detailField.alignment = .left
    detailField.textColor = HomeTheme.secondaryText
    detailField.lineBreakMode = .byTruncatingMiddle
    detailField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    for field in [latencyField, speedField] {
      field.font = .monospacedDigitSystemFont(ofSize: HomeTheme.TextStyle.callout.font.pointSize, weight: .medium)
      field.alignment = .right
      field.setContentHuggingPriority(.required, for: .horizontal)
      field.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    speedField.font = .monospacedDigitSystemFont(ofSize: HomeTheme.TextStyle.caption1.font.pointSize, weight: .medium)

    routeCaption.textColor = HomeTheme.secondaryText
    routeCaption.setContentHuggingPriority(.required, for: .horizontal)
    routePopup.font = HomeTheme.TextStyle.caption1.font(weight: .medium)
    routePopup.target = self
    routePopup.action = #selector(routePopupChanged)
    routePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    routePopup.setAccessibilityLabel("Routing")

    let text = NSStackView(views: [nameField, detailField])
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 2
    text.setHuggingPriority(.defaultLow, for: .horizontal)

    let metrics = NSStackView(views: [latencyField, speedField])
    metrics.orientation = .vertical
    metrics.alignment = .trailing
    metrics.spacing = 2
    metrics.setContentHuggingPriority(.required, for: .horizontal)

    text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    text.setHuggingPriority(.defaultLow, for: .horizontal)
    let top = NSStackView(views: [text, metrics])
    top.orientation = .horizontal
    top.alignment = .centerY
    top.spacing = 8
    top.distribution = .fill

    // Список маршрута не растягиваем: он должен читаться как выбор, а не как поле ввода.
    let routeSpacer = NSView()
    routeSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    routeSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let routeRow = NSStackView(views: [routeCaption, routePopup, routeSpacer])
    routeRow.orientation = .horizontal
    routeRow.alignment = .centerY
    routeRow.spacing = 8
    routeRow.distribution = .fill

    column = NSStackView(views: [top, routeRow])
    column.orientation = .vertical
    // .width не растягивал строки: содержимое прижималось вправо.
    // Ширину строк задаём явно, а выравнивание — по левому краю.
    column.alignment = .leading
    column.spacing = 6

    addSubview(card)
    card.addSubview(column)
    card.translatesAutoresizingMaskIntoConstraints = false
    column.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      card.topAnchor.constraint(equalTo: topAnchor, constant: 1),
      card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
      card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
      card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
      column.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
      column.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
      column.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
      column.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
      latencyField.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
      speedField.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
      routePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
      routePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 220),
      text.trailingAnchor.constraint(lessThanOrEqualTo: metrics.leadingAnchor, constant: -8),
      top.widthAnchor.constraint(equalTo: column.widthAnchor),
      routeRow.widthAnchor.constraint(equalTo: column.widthAnchor),
      heightAnchor.constraint(greaterThanOrEqualToConstant: HomeTheme.minHitTarget + 36),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(
    name: String,
    detail: String,
    latency: String,
    latencyColor: NSColor,
    speed: String,
    speedColor: NSColor,
    isActive: Bool,
    routeProfileID: Int?,
    routes: [(id: Int, name: String)],
    defaultRouteName: String,
    onRouteChanged: @escaping (Int?) -> Void
  ) {
    self.onRouteChanged = onRouteChanged
    nameField.stringValue = name
    nameField.toolTip = name
    detailField.stringValue = detail
    detailField.toolTip = detail
    latencyField.stringValue = latency
    latencyField.textColor = latencyColor
    speedField.stringValue = speed
    speedField.textColor = speedColor
    nameField.textColor = isActive ? HomeTheme.accent : HomeTheme.primaryText
    card.layer?.borderColor = HomeTheme.cgColor(isActive ? HomeTheme.accent : HomeTheme.border)
    card.layer?.backgroundColor = HomeTheme.cgColor(isActive ? HomeTheme.accentMuted : HomeTheme.elevatedBackground)

    isConfiguring = true
    defer { isConfiguring = false }
    routePopup.removeAllItems()
    routePopup.addItem(withTitle: "Default (\(defaultRouteName))")
    routePopup.lastItem?.tag = 0
    for route in routes {
      routePopup.addItem(withTitle: route.name)
      routePopup.lastItem?.tag = route.id
    }
    if let routeProfileID,
       let item = routePopup.itemArray.first(where: { $0.tag == routeProfileID })
    {
      routePopup.select(item)
    } else {
      routePopup.selectItem(at: 0)
    }

    let routeLabel = routePopup.titleOfSelectedItem ?? "Default"
    setAccessibilityLabel(
      "\(name), \(detail), routing \(routeLabel), latency \(latency), speed \(speed)\(isActive ? ", selected" : "")"
    )
  }

  @objc private func routePopupChanged() {
    guard !isConfiguring else { return }
    let tag = routePopup.selectedItem?.tag ?? 0
    onRouteChanged?(tag == 0 ? nil : tag)
  }
}
