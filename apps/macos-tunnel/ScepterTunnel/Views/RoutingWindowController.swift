import AppKit
import Security
import UniformTypeIdentifiers

/// Route profiles + rules + remote rule-set manager (embedded in main window).
final class RoutingViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
  private let store = ProfileStore.shared
  private var routes: [RouteProfile] = []
  private var ruleSets: [RemoteRuleSet] = []
  private var filteredRuleSets: [RemoteRuleSet] = []
  private var selectedRouteIndex: Int = 0
  /// Sticky editing target across reloads (not the app-global Default unless chosen).
  private var editingRouteID: Int?
  private var editingRules: [RouteRule] = []
  /// Ignores `tableViewSelectionDidChange` while we reload / programmatically restore selection.
  /// Without this, `reloadData()` briefly selects row 0 (often app Default) and overwrites
  /// `selectedRouteIndex` / `editingRouteID` before restore — subsequent rule-set enables
  /// then write `[auto]` rules onto Default.
  private var suppressRouteSelectionHandler = false

  private var routesTable: NSTableView!
  private var rulesTable: NSTableView!
  private var ruleSetsTable: NSTableView!
  private var ruleSetFilterField: NSSearchField!
  private var nameField: NSTextField!
  private var defaultOutboundPopup: NSPopUpButton!
  private var routeSwitcherPopup: NSPopUpButton!
  private var editingContextLabel: NSTextField!
  private var onChanged: (() -> Void)?
  private var onLog: ((String) -> Void)?
  private var onClose: (() -> Void)?

  init(onChanged: (() -> Void)? = nil, onLog: ((String) -> Void)? = nil, onClose: (() -> Void)? = nil) {
    self.onChanged = onChanged
    self.onLog = onLog
    self.onClose = onClose
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    view = buildContent()
    reloadFromStore()
  }

  private var hostWindow: NSWindow? { view.window }

  private func buildContent() -> NSView {
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.windowBackground)

    routeSwitcherPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    routeSwitcherPopup.target = self
    routeSwitcherPopup.action = #selector(routeSwitcherChanged)
    routeSwitcherPopup.translatesAutoresizingMaskIntoConstraints = false

    editingContextLabel = NSTextField(wrappingLabelWithString: "")
    editingContextLabel.font = .systemFont(ofSize: 12, weight: .semibold)
    editingContextLabel.textColor = .labelColor
    editingContextLabel.maximumNumberOfLines = 2
    editingContextLabel.lineBreakMode = .byWordWrapping

    let switcherRow = NSStackView(views: [
      labeled("Edit route", routeSwitcherPopup),
      editingContextLabel,
    ])
    switcherRow.orientation = .vertical
    switcherRow.spacing = 4
    switcherRow.alignment = .leading

    routesTable = makeTable(columns: [("name", "Route profile", 160)])
    routesTable.delegate = self
    routesTable.dataSource = self
    let routesScroll = wrap(routesTable)

    let addRoute = NSButton(title: "+", target: self, action: #selector(addRoute))
    let delRoute = NSButton(title: "−", target: self, action: #selector(deleteRoute))
    addRoute.bezelStyle = .roundRect
    delRoute.bezelStyle = .roundRect
    let routeButtons = NSStackView(views: [addRoute, delRoute])
    routeButtons.orientation = .horizontal

    nameField = NSTextField(string: "")
    nameField.placeholderString = "Route name"
    defaultOutboundPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    rebuildOutboundPopup(defaultOutboundPopup, titlePrefix: "Final: ")

    rulesTable = makeTable(columns: [
      ("name", "Rule", 100),
      ("match", "Match", 260),
      ("outbound", "Outbound", 140),
    ])
    rulesTable.delegate = self
    rulesTable.dataSource = self
    rulesTable.doubleAction = #selector(editSelectedRule)
    let rulesScroll = wrap(rulesTable)

    let addRule = NSButton(title: "Add Rule", target: self, action: #selector(addRule))
    let editRule = NSButton(title: "Edit Rule", target: self, action: #selector(editSelectedRule))
    let delRule = NSButton(title: "Delete Rule", target: self, action: #selector(deleteRule))
    let perApp = NSButton(title: "Per-App…", target: self, action: #selector(editPerAppRules))
    for b in [addRule, editRule, delRule, perApp] {
      b.bezelStyle = .rounded
    }
    let ruleButtons = NSStackView(views: [addRule, editRule, delRule, perApp])
    ruleButtons.spacing = 8

    let multiHint = NSTextField(wrappingLabelWithString: "Multi-outbound: Final and each rule can target Direct / Block / Proxy (primary Connect profile) or any saved profile (tags proxy-<id>). Example: geosite-ru → Profile A, Final → Profile B.")
    multiHint.font = .systemFont(ofSize: 11)
    multiHint.textColor = .secondaryLabelColor
    multiHint.maximumNumberOfLines = 3

    ruleSetsTable = makeTable(columns: [
      ("on", "On", 36),
      ("tag", "Tag", 160),
      ("url", "URL", 340),
      ("status", "Status", 140),
    ])
    ruleSetsTable.delegate = self
    ruleSetsTable.dataSource = self
    let ruleSetsScroll = wrap(ruleSetsTable)

    ruleSetFilterField = NSSearchField(string: "")
    ruleSetFilterField.placeholderString = "Filter tag or URL…"
    ruleSetFilterField.target = self
    ruleSetFilterField.action = #selector(ruleSetFilterChanged)
    ruleSetFilterField.sendsSearchStringImmediately = true
    ruleSetFilterField.translatesAutoresizingMaskIntoConstraints = false

    let addRS = NSButton(title: "Add URL…", target: self, action: #selector(addRuleSet))
    let toggleRS = NSButton(title: "Enable/Disable", target: self, action: #selector(toggleRuleSet))
    let refreshOne = NSButton(title: "Download", target: self, action: #selector(downloadSelectedRuleSet))
    let refreshAll = NSButton(title: "Refresh Enabled", target: self, action: #selector(downloadEnabledRuleSets))
    let delRS = NSButton(title: "Delete", target: self, action: #selector(deleteRuleSet))
    for b in [addRS, toggleRS, refreshOne, refreshAll, delRS] {
      b.bezelStyle = .rounded
    }
    let rsButtons = NSStackView(views: [addRS, toggleRS, refreshOne, refreshAll, delRS])
    rsButtons.spacing = 8
    rsButtons.orientation = .horizontal

    let save = NSButton(title: "Save", target: self, action: #selector(saveCurrent))
    let useDefault = NSButton(title: "Use as Default", target: self, action: #selector(useAsDefault))
    let close = NSButton(title: "Done", target: self, action: #selector(closePane))
    save.bezelStyle = .rounded
    useDefault.bezelStyle = .rounded
    close.bezelStyle = .rounded
    let bottom = NSStackView(views: [useDefault, NSView(), save, close])
    bottom.orientation = .horizontal
    bottom.spacing = 8

    let leftLabel = NSTextField(labelWithString: "Route profiles")
    leftLabel.font = .boldSystemFont(ofSize: 12)
    let rightLabel = NSTextField(labelWithString: "Rules")
    rightLabel.font = .boldSystemFont(ofSize: 12)
    let rsLabel = NSTextField(labelWithString: "Remote rule-sets (.srs)")
    rsLabel.font = .boldSystemFont(ofSize: 12)
    let rsHint = NSTextField(wrappingLabelWithString: "Enable a curated set to download it and auto-wire an [auto] rule on the route being edited (banner above). List selection = editing target. “Default” badge = app-wide fallback for unbound proxy profiles (Preferences / Use as Default). Toolbar Routing checkboxes target the selected proxy profile’s route.")
    rsHint.font = .systemFont(ofSize: 11)
    rsHint.textColor = .secondaryLabelColor
    rsHint.maximumNumberOfLines = 4
    rsHint.lineBreakMode = .byWordWrapping

    let routesLegend = NSTextField(wrappingLabelWithString: "Selection highlights the route you edit. Only the app Default shows a Default badge.")
    routesLegend.font = .systemFont(ofSize: 10)
    routesLegend.textColor = .tertiaryLabelColor
    routesLegend.maximumNumberOfLines = 2

    let left = NSStackView(views: [leftLabel, routesScroll, routesLegend, routeButtons])
    left.orientation = .vertical
    left.spacing = 6
    left.alignment = .leading

    let header = NSStackView(views: [
      labeled("Name", nameField),
      labeled("Final", defaultOutboundPopup),
    ])
    header.orientation = .vertical
    header.spacing = 6
    header.alignment = .leading

    let right = NSStackView(views: [rightLabel, header, multiHint, rulesScroll, ruleButtons])
    right.orientation = .vertical
    right.spacing = 6
    right.alignment = .leading

    let split = NSStackView(views: [left, right])
    split.orientation = .horizontal
    split.spacing = 12
    split.alignment = .top

    let rsHeader = NSStackView(views: [rsLabel, ruleSetFilterField])
    rsHeader.orientation = .horizontal
    rsHeader.spacing = 12
    rsHeader.alignment = .centerY
    rsHeader.distribution = .fill

    let rsSection = NSStackView(views: [rsHeader, rsHint, ruleSetsScroll])
    rsSection.orientation = .vertical
    rsSection.spacing = 6
    rsSection.alignment = .leading

    let main = NSStackView(views: [switcherRow, split, rsSection])
    main.orientation = .vertical
    main.spacing = 12
    main.alignment = .leading
    main.translatesAutoresizingMaskIntoConstraints = false

    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = main

    let clip = scroll.contentView
    NSLayoutConstraint.activate([
      main.topAnchor.constraint(equalTo: clip.topAnchor),
      main.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      main.widthAnchor.constraint(equalTo: clip.widthAnchor),
    ])

    // Sticky footer: rule-set actions + Save/Done stay above the Dock.
    let footer = NSStackView(views: [rsButtons, bottom])
    footer.orientation = .vertical
    footer.spacing = 8
    footer.alignment = .leading
    footer.translatesAutoresizingMaskIntoConstraints = false

    root.addSubview(scroll)
    root.addSubview(footer)

    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: HomeTheme.marginCompact),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),

      footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -HomeTheme.marginCompact),
      footer.widthAnchor.constraint(equalTo: scroll.widthAnchor),
      rsButtons.widthAnchor.constraint(equalTo: footer.widthAnchor),
      bottom.widthAnchor.constraint(equalTo: footer.widthAnchor),

      routesScroll.widthAnchor.constraint(equalToConstant: 200),
      routesScroll.heightAnchor.constraint(equalToConstant: 180),
      rulesScroll.heightAnchor.constraint(equalToConstant: 160),
      ruleSetsScroll.heightAnchor.constraint(equalToConstant: 160),
      ruleSetsScroll.widthAnchor.constraint(equalTo: rsSection.widthAnchor),
      ruleSetFilterField.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
      nameField.widthAnchor.constraint(equalToConstant: 240),
      routeSwitcherPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
      switcherRow.widthAnchor.constraint(equalTo: main.widthAnchor),
      split.widthAnchor.constraint(equalTo: main.widthAnchor),
      rsSection.widthAnchor.constraint(equalTo: main.widthAnchor),
      rsHeader.widthAnchor.constraint(equalTo: rsSection.widthAnchor),
    ])
    return root
  }

  private func reloadFromStore() {
    routes = store.routeProfiles
    ruleSets = store.ruleSets
    applyRuleSetFilter()
    resolveSelectedRouteIndex()
    // Capture after resolve — selection handler must not clobber this during reloadData.
    let restoreIndex = selectedRouteIndex
    let restoreID = editingRouteID
    let previousDefault = defaultOutboundPopup?.selectedItem?.tag
    rebuildOutboundPopup(defaultOutboundPopup, titlePrefix: "Final: ")
    if let previousDefault,
       let item = defaultOutboundPopup.itemArray.first(where: { $0.tag == previousDefault })
    {
      defaultOutboundPopup.select(item)
    }
    loadEditingFromSelection()
    rebuildRouteSwitcher()
    updateEditingContext()
    suppressRouteSelectionHandler = true
    defer { suppressRouteSelectionHandler = false }
    routesTable.reloadData()
    rulesTable.reloadData()
    if routes.indices.contains(restoreIndex) {
      selectedRouteIndex = restoreIndex
      editingRouteID = restoreID ?? routes[restoreIndex].id
      routesTable.selectRowIndexes(IndexSet(integer: restoreIndex), byExtendingSelection: false)
    }
  }

  /// Prefer sticky editing route → selected proxy profile's effective route → app default.
  private func resolveSelectedRouteIndex() {
    let preferredID = editingRouteID
      ?? store.effectiveRouteForActiveProfile?.id
      ?? store.selectedRouteID
    if let idx = routes.firstIndex(where: { $0.id == preferredID }) {
      selectedRouteIndex = idx
    } else {
      selectedRouteIndex = 0
    }
    editingRouteID = routes.indices.contains(selectedRouteIndex) ? routes[selectedRouteIndex].id : nil
  }

  /// Route currently selected for editing — never `settings.current_route_id` unless that is the selection.
  private func currentEditingRoute() -> RouteProfile? {
    if let editingRouteID,
       let route = routes.first(where: { $0.id == editingRouteID })
         ?? store.routeProfiles.first(where: { $0.id == editingRouteID })
    {
      return route
    }
    guard routes.indices.contains(selectedRouteIndex) else { return nil }
    return routes[selectedRouteIndex]
  }

  /// Flush in-memory name/rules onto the editing route (does not change app Default).
  @discardableResult
  private func flushEditingRouteToStore() throws -> RouteProfile {
    guard var profile = currentEditingRoute() else {
      throw ShareLinkParser.ParseError(message: "No route selected for editing")
    }
    profile.name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if profile.name.isEmpty { profile.name = "Unnamed" }
    profile.defaultOutboundID = defaultOutboundPopup.selectedItem?.tag ?? OutboundSentinel.proxy.rawValue
    profile.rules = editingRules.enumerated().map { idx, r in
      var copy = r
      copy.order = idx
      return copy
    }
    let saved = try store.saveRouteProfile(profile)
    editingRouteID = saved.id
    if let idx = store.routeProfiles.firstIndex(where: { $0.id == saved.id }) {
      routes = store.routeProfiles
      selectedRouteIndex = idx
    }
    return saved
  }

  private func applyRuleSetFilter() {
    let q = ruleSetFilterField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if q.isEmpty {
      filteredRuleSets = ruleSets
    } else {
      filteredRuleSets = ruleSets.filter {
        $0.tag.localizedCaseInsensitiveContains(q) || $0.url.localizedCaseInsensitiveContains(q)
      }
    }
    ruleSetsTable?.reloadData()
  }

  @objc private func ruleSetFilterChanged() {
    applyRuleSetFilter()
  }

  private func selectedFilteredRuleSet() -> RemoteRuleSet? {
    let row = ruleSetsTable.selectedRow
    guard filteredRuleSets.indices.contains(row) else { return nil }
    return filteredRuleSets[row]
  }

  private func loadEditingFromSelection() {
    guard routes.indices.contains(selectedRouteIndex) else {
      editingRules = []
      nameField?.stringValue = ""
      editingRouteID = nil
      return
    }
    let r = routes[selectedRouteIndex]
    editingRouteID = r.id
    nameField.stringValue = r.name
    editingRules = r.rules
    if let item = defaultOutboundPopup.itemArray.first(where: { $0.tag == r.defaultOutboundID }) {
      defaultOutboundPopup.select(item)
    } else {
      defaultOutboundPopup.selectItem(at: 0)
    }
  }

  private func rebuildRouteSwitcher() {
    guard let popup = routeSwitcherPopup else { return }
    popup.removeAllItems()
    for route in routes {
      let defaultMark = route.id == store.selectedRouteID ? " — Default" : ""
      let usage = store.routeUsageSummary(for: route.id, highlighting: store.selectedProfile)
      popup.addItem(withTitle: "\(route.name)\(defaultMark) — \(usage)")
      popup.lastItem?.tag = route.id
      if route.id == store.selectedRouteID {
        popup.lastItem?.toolTip = "App-wide default for unbound profiles"
      }
    }
    if let editingRouteID,
       let item = popup.itemArray.first(where: { $0.tag == editingRouteID })
    {
      popup.select(item)
    } else if !popup.itemArray.isEmpty {
      popup.selectItem(at: min(selectedRouteIndex, popup.numberOfItems - 1))
    }
  }

  private func updateEditingContext() {
    guard let label = editingContextLabel else { return }
    guard let route = currentEditingRoute() else {
      label.stringValue = "No route selected"
      return
    }
    let usage = store.routeUsageSummary(for: route.id, highlighting: store.selectedProfile)
    let defaultNote = route.id == store.selectedRouteID ? " · app Default" : ""
    label.stringValue = "Editing route: \(route.name)\(defaultNote) (\(usage))"
  }

  private func selectRoute(at index: Int) {
    guard routes.indices.contains(index) else { return }
    let changed = selectedRouteIndex != index || editingRouteID != routes[index].id
    selectedRouteIndex = index
    editingRouteID = routes[index].id
    if changed {
      loadEditingFromSelection()
      rulesTable.reloadData()
    }
    updateEditingContext()
    rebuildRouteSwitcher()
    if routesTable.selectedRow != index {
      routesTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    }
  }

  @objc private func routeSwitcherChanged() {
    let id = routeSwitcherPopup.selectedItem?.tag
    guard let id, let idx = routes.firstIndex(where: { $0.id == id }) else { return }
    selectRoute(at: idx)
  }

  private func log(_ line: String) {
    onLog?(line)
  }

  // MARK: - Actions

  @objc private func addRoute() {
    do {
      let created = try store.saveRouteProfile(RouteProfile(
        id: 0,
        name: "Route \(routes.count + 1)",
        defaultOutboundID: OutboundSentinel.proxy.rawValue,
        rules: []
      ))
      editingRouteID = created.id
      reloadFromStore()
      if let idx = routes.firstIndex(where: { $0.id == created.id }) {
        selectRoute(at: idx)
      }
      onChanged?()
    } catch {
      showAlert(error)
    }
  }

  @objc private func deleteRoute() {
    guard routes.indices.contains(selectedRouteIndex) else { return }
    let id = routes[selectedRouteIndex].id
    do {
      try store.deleteRouteProfile(id: id)
      editingRouteID = nil
      reloadFromStore()
      onChanged?()
    } catch {
      showAlert(error)
    }
  }

  @objc private func addRule() {
    let editor = RuleEditorSheet(rule: RouteRule.blank(order: editingRules.count), profiles: sortedProfiles()) { [weak self] rule in
      self?.editingRules.append(rule)
      self?.rulesTable.reloadData()
    }
    guard let hostWindow else { return }
    hostWindow.beginSheet(editor) { _ in }
  }

  @objc private func editSelectedRule() {
    let row = rulesTable.selectedRow
    guard editingRules.indices.contains(row) else { return }
    let editor = RuleEditorSheet(rule: editingRules[row], profiles: sortedProfiles()) { [weak self] rule in
      self?.editingRules[row] = rule
      self?.rulesTable.reloadData()
    }
    guard let hostWindow else { return }
    hostWindow.beginSheet(editor) { _ in }
  }

  @objc private func editPerAppRules() {
    let existing = editingRules.filter(\.isAppRule)
    let sheet = PerAppRulesSheet(rules: existing, profiles: sortedProfiles()) { [weak self] appRules in
      guard let self else { return }
      let others = self.editingRules.filter { !$0.isAppRule }
      self.editingRules = others + appRules
      self.rulesTable.reloadData()
    }
    guard let hostWindow else { return }
    hostWindow.beginSheet(sheet) { _ in }
  }

  @objc private func deleteRule() {
    let row = rulesTable.selectedRow
    guard editingRules.indices.contains(row) else { return }
    editingRules.remove(at: row)
    rulesTable.reloadData()
  }

  @objc private func addRuleSet() {
    let sheet = RuleSetURLSheet { [weak self] tag, url in
      guard let self else { return }
      guard let pinnedID = self.editingRouteID ?? self.currentEditingRoute()?.id else {
        self.showAlert(ShareLinkParser.ParseError(message: "No route selected for editing"))
        return
      }
      do {
        let target = try self.flushEditingRouteToStore()
        guard target.id == pinnedID else {
          throw ShareLinkParser.ParseError(
            message: "Editing route drifted (pinned id \(pinnedID), flushed id \(target.id))"
          )
        }
        let saved = try self.store.saveRuleSet(RemoteRuleSet(
          id: 0,
          tag: tag,
          url: url,
          format: "binary",
          enabled: true,
          localFilename: "\(tag).srs",
          lastDownloadedAt: nil,
          lastError: "",
          displayOrder: -1
        ))
        let route = self.store.routeProfiles.first(where: { $0.id == pinnedID }) ?? target
        let synced = try self.store.syncAutoRouteRules(
          on: route,
          togglingTag: tag,
          enabled: true
        )
        let confirmation = "Added [auto] rules to route: \(route.name) (id: \(pinnedID))"
        self.log(
          "Added rule-set \(tag) → enabled; [auto] rules \(synced ? "updated" : "unchanged") on route “\(route.name)” (id: \(pinnedID))"
        )
        self.log(confirmation)
        self.store.downloadRuleSet(id: saved.id, log: { [weak self] line in
          self?.log(line)
        }) { [weak self] _ in
          self?.editingRouteID = pinnedID
          self?.reloadFromStore()
          self?.flashAutoRuleConfirmation(confirmation)
          self?.onChanged?()
        }
        self.editingRouteID = pinnedID
        self.reloadFromStore()
        self.flashAutoRuleConfirmation(confirmation)
        self.onChanged?()
      } catch {
        self.showAlert(error)
      }
    }
    guard let hostWindow else { return }
    hostWindow.beginSheet(sheet) { _ in }
  }

  @objc private func toggleRuleSet() {
    guard let item = selectedFilteredRuleSet() else { return }
    applyRuleSetEnabled(id: item.id, enabled: !item.enabled)
  }

  @objc private func ruleSetCheckboxToggled(_ sender: NSButton) {
    let id = sender.tag
    guard store.ruleSets.contains(where: { $0.id == id }) else { return }
    applyRuleSetEnabled(id: id, enabled: sender.state == .on)
  }

  private func applyRuleSetEnabled(id: Int, enabled: Bool) {
    // Pin the editing route id before any flush/reload side effects.
    guard let pinnedID = editingRouteID ?? currentEditingRoute()?.id else {
      showAlert(ShareLinkParser.ParseError(message: "No route selected for editing"))
      return
    }
    do {
      let target = try flushEditingRouteToStore()
      guard target.id == pinnedID else {
        throw ShareLinkParser.ParseError(
          message: "Editing route drifted (pinned id \(pinnedID), flushed id \(target.id))"
        )
      }
      let result = try store.setRuleSetEnabled(id: id, enabled: enabled, syncOntoRouteID: pinnedID)
      let tag = store.ruleSets.first(where: { $0.id == id })?.tag ?? "#\(id)"
      let routeName = result.targetRoute?.name ?? target.name
      let routeID = result.targetRoute?.id ?? pinnedID
      let confirmation =
        enabled
        ? "Added [auto] rules to route: \(routeName) (id: \(routeID))"
        : "Updated [auto] rules on route: \(routeName) (id: \(routeID))"
      log(
        "Rule-set \(tag) → \(enabled ? "enabled" : "disabled") on editing route “\(routeName)” (id: \(routeID))"
          + (result.rulesChanged ? "; [auto] rules written" : "; [auto] rules unchanged")
      )
      log(confirmation)
      if enabled {
        store.downloadRuleSet(id: id, log: { [weak self] line in self?.log(line) }) { [weak self] _ in
          self?.editingRouteID = pinnedID
          self?.reloadFromStore()
          self?.flashAutoRuleConfirmation(confirmation)
          self?.onChanged?()
        }
      }
      editingRouteID = pinnedID
      reloadFromStore()
      flashAutoRuleConfirmation(confirmation)
      onChanged?()
    } catch {
      showAlert(error)
      editingRouteID = pinnedID
      reloadFromStore()
    }
  }

  /// Banner confirmation so the user can see which route received `[auto]` rules.
  private func flashAutoRuleConfirmation(_ message: String) {
    guard let label = editingContextLabel else { return }
    let previous = label.stringValue
    label.stringValue = message
    label.textColor = .systemGreen
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak label] in
      guard let self, let label else { return }
      // Only restore if another confirmation hasn't replaced this message.
      if label.stringValue == message {
        label.textColor = .labelColor
        self.updateEditingContext()
      } else if label.stringValue == previous {
        label.textColor = .labelColor
      }
    }
  }

  @objc private func downloadSelectedRuleSet() {
    guard let item = selectedFilteredRuleSet() else { return }
    store.downloadRuleSet(id: item.id, log: { [weak self] line in self?.log(line) }) { [weak self] result in
      self?.reloadFromStore()
      if case .failure(let error) = result {
        self?.showAlert(error)
      } else {
        self?.onChanged?()
      }
    }
  }

  @objc private func downloadEnabledRuleSets() {
    store.downloadEnabledRuleSets(log: { [weak self] line in self?.log(line) }) { [weak self] in
      self?.reloadFromStore()
      self?.onChanged?()
    }
  }

  @objc private func deleteRuleSet() {
    guard let item = selectedFilteredRuleSet() else { return }
    do {
      try store.deleteRuleSet(id: item.id)
      log("Deleted rule-set \(item.tag)")
      reloadFromStore()
      onChanged?()
    } catch {
      showAlert(error)
    }
  }

  @objc private func saveCurrent() {
    do {
      _ = try flushEditingRouteToStore()
      reloadFromStore()
      onChanged?()
    } catch {
      showAlert(error)
    }
  }

  @objc private func useAsDefault() {
    do {
      let saved = try flushEditingRouteToStore()
      store.selectRoute(saved.id)
      log("App default route → “\(saved.name)” (id: \(saved.id))")
      updateEditingContext()
      rebuildRouteSwitcher()
      routesTable.reloadData()
      onChanged?()
    } catch {
      showAlert(error)
    }
  }

  @objc private func closePane() {
    onClose?()
  }

  // MARK: - Tables

  func numberOfRows(in tableView: NSTableView) -> Int {
    if tableView === routesTable { return routes.count }
    if tableView === ruleSetsTable { return filteredRuleSets.count }
    return editingRules.count
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    if tableView === routesTable {
      return routeRowView(row: row)
    }
    if tableView === ruleSetsTable {
      return ruleSetCell(tableColumn: tableColumn, row: row)
    }
    return ruleCell(tableColumn: tableColumn, row: row)
  }

  private func routeRowView(row: Int) -> NSView {
    let id = NSUserInterfaceItemIdentifier("routeRow")
    let cell = routesTable.makeView(withIdentifier: id, owner: self) as? RouteNameCellView ?? {
      let c = RouteNameCellView()
      c.identifier = id
      return c
    }()

    let r = routes[row]
    let isAppDefault = r.id == store.selectedRouteID
    cell.configure(name: r.name, showDefaultBadge: isAppDefault)
    if isAppDefault {
      cell.toolTip = "App-wide default for unbound profiles. Selection highlight marks the route you are editing."
    } else {
      cell.toolTip = "Select this row to edit. Use “Use as Default” to make it the app-wide fallback."
    }
    return cell
  }

  private func ruleSetCell(tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard filteredRuleSets.indices.contains(row) else { return nil }
    let item = filteredRuleSets[row]
    switch tableColumn?.identifier.rawValue {
    case "on":
      let id = NSUserInterfaceItemIdentifier("rsOn")
      let button = ruleSetsTable.makeView(withIdentifier: id, owner: self) as? NSButton ?? {
        let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(ruleSetCheckboxToggled(_:)))
        b.identifier = id
        b.imagePosition = .imageOnly
        return b
      }()
      button.target = self
      button.action = #selector(ruleSetCheckboxToggled(_:))
      button.tag = item.id
      // Avoid action firing from programmatic state updates during reload.
      let desired: NSControl.StateValue = item.enabled ? .on : .off
      if button.state != desired {
        button.target = nil
        button.state = desired
        button.target = self
      }
      button.toolTip = "Enable on the route being edited (“\(currentEditingRoute()?.name ?? "—")”). Writes [auto] rules there."
      return button
    case "tag":
      return textCell(item.tag, in: ruleSetsTable)
    case "url":
      return textCell(item.url, in: ruleSetsTable)
    case "status":
      return textCell(item.statusLabel, in: ruleSetsTable)
    default:
      return textCell("", in: ruleSetsTable)
    }
  }

  private func ruleCell(tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard editingRules.indices.contains(row) else { return nil }
    let rule = editingRules[row]
    switch tableColumn?.identifier.rawValue {
    case "name":
      return textCell(rule.name, in: rulesTable)
    case "match":
      return textCell(matchSummary(rule), in: rulesTable)
    case "outbound":
      return textCell(outboundLabel(rule.outboundID), in: rulesTable)
    default:
      return textCell("", in: rulesTable)
    }
  }

  private func textCell(_ text: String, in tableView: NSTableView) -> NSView {
    let id = NSUserInterfaceItemIdentifier("textCell")
    let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? {
      let c = NSTableCellView()
      c.identifier = id
      let tf = NSTextField(labelWithString: "")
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
    cell.textField?.stringValue = text
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !suppressRouteSelectionHandler else { return }
    guard let table = notification.object as? NSTableView, table === routesTable else { return }
    let row = routesTable.selectedRow
    guard routes.indices.contains(row) else { return }
    selectRoute(at: row)
  }

  private func matchSummary(_ rule: RouteRule) -> String {
    var parts: [String] = []
    if !rule.domain.isEmpty { parts.append("domain:\(rule.domain.joined(separator: ","))") }
    if !rule.domainSuffix.isEmpty { parts.append("suffix:\(rule.domainSuffix.joined(separator: ","))") }
    if !rule.domainKeyword.isEmpty { parts.append("kw:\(rule.domainKeyword.joined(separator: ","))") }
    if !rule.ipCIDR.isEmpty { parts.append("ip:\(rule.ipCIDR.joined(separator: ","))") }
    if !rule.processName.isEmpty { parts.append("proc:\(rule.processName.joined(separator: ","))") }
    if !rule.processPath.isEmpty { parts.append("path:\(rule.processPath.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ","))") }
    if !rule.ruleSet.isEmpty { parts.append("rs:\(rule.ruleSet.joined(separator: ","))") }
    return parts.isEmpty ? "—" : parts.joined(separator: " · ")
  }

  private func outboundLabel(_ id: Int) -> String {
    OutboundRef.displayName(for: id, profiles: sortedProfiles())
  }

  private func sortedProfiles() -> [VPNProfile] {
    store.profiles.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  private func rebuildOutboundPopup(_ popup: NSPopUpButton?, titlePrefix: String = "") {
    guard let popup else { return }
    let selected = popup.selectedItem?.tag
    popup.removeAllItems()
    OutboundMenu.populate(popup, profiles: sortedProfiles(), titlePrefix: titlePrefix)
    if let selected, let item = popup.itemArray.first(where: { $0.tag == selected }) {
      popup.select(item)
    }
  }

  private func makeTable(columns: [(String, String, CGFloat)]) -> NSTableView {
    let table = NSTableView()
    table.style = .plain
    table.rowHeight = 24
    table.allowsEmptySelection = false
    for (id, title, width) in columns {
      let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
      col.title = title
      col.width = width
      table.addTableColumn(col)
    }
    return table
  }

  private func wrap(_ table: NSTableView) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false
    return scroll
  }

  private func labeled(_ title: String, _ control: NSView) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 11)
    let row = NSStackView(views: [label, control])
    row.orientation = .horizontal
    row.spacing = 8
    return row
  }

  private func showAlert(_ error: Error) {
    guard let hostWindow else { return }
    NSAlert(error: error).beginSheetModal(for: hostWindow)
  }
}

// MARK: - Route list cell

private final class RouteNameCellView: NSTableCellView {
  private let nameLabel = NSTextField(labelWithString: "")
  private let defaultBadge = NSTextField(labelWithString: "Default")

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    nameLabel.lineBreakMode = .byTruncatingTail
    nameLabel.translatesAutoresizingMaskIntoConstraints = false
    defaultBadge.font = .systemFont(ofSize: 10, weight: .medium)
    defaultBadge.textColor = .secondaryLabelColor
    defaultBadge.isHidden = true
    defaultBadge.toolTip = "App-wide default for unbound profiles"
    defaultBadge.translatesAutoresizingMaskIntoConstraints = false
    defaultBadge.setContentHuggingPriority(.required, for: .horizontal)
    let stack = NSStackView(views: [nameLabel, defaultBadge])
    stack.orientation = .horizontal
    stack.spacing = 6
    stack.alignment = .centerY
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    textField = nameLabel
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(name: String, showDefaultBadge: Bool) {
    nameLabel.stringValue = name
    defaultBadge.isHidden = !showDefaultBadge
  }
}

// MARK: - Outbound menu helper

enum OutboundMenu {
  static func populate(_ popup: NSPopUpButton, profiles: [VPNProfile], titlePrefix: String = "") {
    popup.removeAllItems()
    for s in OutboundSentinel.allCases {
      popup.addItem(withTitle: titlePrefix + s.displayName)
      popup.lastItem?.tag = s.rawValue
    }
    if !profiles.isEmpty {
      popup.menu?.addItem(.separator())
      let header = NSMenuItem(title: "Saved profiles", action: nil, keyEquivalent: "")
      header.isEnabled = false
      popup.menu?.addItem(header)
      for profile in profiles {
        popup.addItem(withTitle: titlePrefix + profile.name)
        popup.lastItem?.tag = profile.id
      }
    }
  }
}

// MARK: - Rule sheet

private final class RuleEditorSheet: NSWindow {
  private var nameField: NSTextField!
  private var domainField: NSTextField!
  private var suffixField: NSTextField!
  private var keywordField: NSTextField!
  private var ipField: NSTextField!
  private var processField: NSTextField!
  private var processPathField: NSTextField!
  private var ruleSetField: NSTextField!
  private var outboundPopup: NSPopUpButton!
  private var invertCheckbox: NSButton!
  private let onSave: (RouteRule) -> Void
  private var rule: RouteRule
  private let profiles: [VPNProfile]

  init(rule: RouteRule, profiles: [VPNProfile], onSave: @escaping (RouteRule) -> Void) {
    self.rule = rule
    self.profiles = profiles
    self.onSave = onSave
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 540, height: 480),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    title = "Edit Rule"
    isReleasedWhenClosed = false
    contentView = build()
    populate()
  }

  private func build() -> NSView {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 480))
    nameField = field("Rule name")
    domainField = field("example.com (comma or newline)")
    suffixField = field(".cn, google.com")
    keywordField = field("ads, tracker")
    ipField = field("1.1.1.1/32, 10.0.0.0/8")
    processField = field("Chrome, curl")
    processPathField = field("/Applications/Safari.app/Contents/MacOS/Safari")
    ruleSetField = field("geosite-cn, geoip-cn")
    outboundPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    OutboundMenu.populate(outboundPopup, profiles: profiles)
    invertCheckbox = NSButton(checkboxWithTitle: "Invert match", target: nil, action: nil)

    let browse = NSButton(title: "Browse .app…", target: self, action: #selector(browseApp))
    browse.bezelStyle = .rounded
    let processRow = NSStackView(views: [processField, browse])
    processRow.orientation = .horizontal
    processRow.spacing = 8

    let help = NSTextField(wrappingLabelWithString: "Process rules match the whole .app bundle (Chromium helpers) and, for Safari, also com.apple.WebKit.Networking. Not Android per-app VPN — shared WebKit XPC may affect other Apple apps.")
    help.font = .systemFont(ofSize: 11)
    help.textColor = .secondaryLabelColor
    help.maximumNumberOfLines = 4

    let stack = NSStackView(views: [
      labeled("Name", nameField),
      labeled("Domain", domainField),
      labeled("Suffix", suffixField),
      labeled("Keyword", keywordField),
      labeled("IP CIDR", ipField),
      labeled("Process", processRow),
      labeled("Proc path", processPathField),
      labeled("Rule-set", ruleSetField),
      labeled("Outbound", outboundPopup),
      invertCheckbox,
      help,
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false

    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelSheet))
    let ok = NSButton(title: "OK", target: self, action: #selector(okSheet))
    cancel.bezelStyle = .rounded
    ok.bezelStyle = .rounded
    ok.keyEquivalent = "\r"
    let buttons = NSStackView(views: [NSView(), cancel, ok])
    buttons.orientation = .horizontal
    buttons.spacing = 8
    buttons.translatesAutoresizingMaskIntoConstraints = false

    root.addSubview(stack)
    root.addSubview(buttons)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      buttons.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 16),
      buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
      nameField.widthAnchor.constraint(equalToConstant: 360),
      domainField.widthAnchor.constraint(equalToConstant: 360),
      suffixField.widthAnchor.constraint(equalToConstant: 360),
      keywordField.widthAnchor.constraint(equalToConstant: 360),
      ipField.widthAnchor.constraint(equalToConstant: 360),
      processField.widthAnchor.constraint(equalToConstant: 260),
      processPathField.widthAnchor.constraint(equalToConstant: 360),
      ruleSetField.widthAnchor.constraint(equalToConstant: 360),
      help.widthAnchor.constraint(equalToConstant: 440),
    ])
    return root
  }

  private func populate() {
    nameField.stringValue = rule.name
    domainField.stringValue = rule.domain.joined(separator: ", ")
    suffixField.stringValue = rule.domainSuffix.joined(separator: ", ")
    keywordField.stringValue = rule.domainKeyword.joined(separator: ", ")
    ipField.stringValue = rule.ipCIDR.joined(separator: ", ")
    processField.stringValue = rule.processName.joined(separator: ", ")
    processPathField.stringValue = rule.processPath.joined(separator: ", ")
    ruleSetField.stringValue = rule.ruleSet.joined(separator: ", ")
    if let item = outboundPopup.itemArray.first(where: { $0.tag == rule.outboundID }) {
      outboundPopup.select(item)
    }
    invertCheckbox.state = rule.invert ? .on : .off
  }

  @objc private func browseApp() {
    MacAppPicker.pickApp(from: self) { [weak self] picked in
      guard let self, let picked else { return }
      if self.processField.stringValue.isEmpty {
        self.processField.stringValue = picked.executableName
      } else if !self.processField.stringValue.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }).contains(picked.executableName) {
        self.processField.stringValue += ", " + picked.executableName
      }
      if self.processPathField.stringValue.isEmpty {
        self.processPathField.stringValue = picked.executablePath
      } else if !self.processPathField.stringValue.contains(picked.executablePath) {
        self.processPathField.stringValue += ", " + picked.executablePath
      }
      if self.nameField.stringValue.isEmpty || self.nameField.stringValue.hasPrefix("Rule ") {
        self.nameField.stringValue = picked.displayName
      }
    }
  }

  @objc private func okSheet() {
    rule.name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    rule.domain = splitList(domainField.stringValue)
    rule.domainSuffix = splitList(suffixField.stringValue)
    rule.domainKeyword = splitList(keywordField.stringValue)
    rule.ipCIDR = splitList(ipField.stringValue)
    rule.processName = splitList(processField.stringValue)
    rule.processPath = splitList(processPathField.stringValue)
    rule.ruleSet = splitList(ruleSetField.stringValue)
    rule.outboundID = outboundPopup.selectedItem?.tag ?? OutboundSentinel.proxy.rawValue
    rule.invert = invertCheckbox.state == .on
    onSave(rule)
    sheetParent?.endSheet(self, returnCode: .OK)
  }

  @objc private func cancelSheet() {
    sheetParent?.endSheet(self, returnCode: .cancel)
  }

  private func splitList(_ text: String) -> [String] {
    text
      .replacingOccurrences(of: "\n", with: ",")
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private func field(_ placeholder: String) -> NSTextField {
    let f = NSTextField(string: "")
    f.placeholderString = placeholder
    return f
  }

  private func labeled(_ title: String, _ control: NSView) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.widthAnchor.constraint(equalToConstant: 70).isActive = true
    let row = NSStackView(views: [label, control])
    row.orientation = .horizontal
    row.spacing = 8
    return row
  }
}

// MARK: - Per-app rules sheet

private final class PerAppRulesSheet: NSWindow, NSTableViewDataSource, NSTableViewDelegate {
  private struct Row {
    var displayName: String
    var processName: String
    var processPath: String
    var outboundID: Int
  }

  private var rows: [Row] = []
  private var table: NSTableView!
  private var addCommonButton: NSButton!
  private let profiles: [VPNProfile]
  private let onSave: ([RouteRule]) -> Void

  init(rules: [RouteRule], profiles: [VPNProfile], onSave: @escaping ([RouteRule]) -> Void) {
    self.profiles = profiles
    self.onSave = onSave
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    title = "Per-App Routing"
    isReleasedWhenClosed = false
    rows = rules.map { rule in
      let name = rule.name.hasPrefix(RouteRule.appRulePrefix)
        ? String(rule.name.dropFirst(RouteRule.appRulePrefix.count))
        : rule.name
      return Row(
        displayName: name,
        processName: rule.processName.first ?? "",
        processPath: rule.processPath.first ?? "",
        outboundID: rule.outboundID
      )
    }
    contentView = build()
  }

  private func build() -> NSView {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))

    let help = NSTextField(wrappingLabelWithString: "Choose Proxy / Direct / Block / another profile per app. Matching uses the .app bundle (so Chrome Helpers count as Chrome). Safari also matches com.apple.WebKit.Networking (shared with other WebKit apps). Re-apply after changing rules, then reconnect the tunnel.")
    help.font = .systemFont(ofSize: 11)
    help.textColor = .secondaryLabelColor
    help.maximumNumberOfLines = 5

    table = NSTableView()
    table.style = .plain
    table.rowHeight = 28
    table.delegate = self
    table.dataSource = self
    for (id, title, width) in [
      ("app", "App", 180),
      ("process", "Process", 140),
      ("outbound", "Mode", 160),
    ] as [(String, String, CGFloat)] {
      let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
      col.title = title
      col.width = width
      table.addTableColumn(col)
    }
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false

    let addCommon = NSButton(title: "Add Common…", target: self, action: #selector(addCommon))
    addCommonButton = addCommon
    let browse = NSButton(title: "Browse .app…", target: self, action: #selector(browseApp))
    let remove = NSButton(title: "Remove", target: self, action: #selector(removeSelected))
    for b in [addCommon, browse, remove] { b.bezelStyle = .rounded }
    let rowButtons = NSStackView(views: [addCommon, browse, remove])
    rowButtons.spacing = 8

    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelSheet))
    let ok = NSButton(title: "Apply", target: self, action: #selector(okSheet))
    cancel.bezelStyle = .rounded
    ok.bezelStyle = .rounded
    ok.keyEquivalent = "\r"
    let bottom = NSStackView(views: [NSView(), cancel, ok])
    bottom.orientation = .horizontal
    bottom.spacing = 8
    bottom.translatesAutoresizingMaskIntoConstraints = false

    let stack = NSStackView(views: [help, scroll, rowButtons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false

    root.addSubview(stack)
    root.addSubview(bottom)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      scroll.heightAnchor.constraint(equalToConstant: 240),
      scroll.widthAnchor.constraint(equalToConstant: 600),
      help.widthAnchor.constraint(equalToConstant: 600),
      bottom.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 14),
      bottom.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      bottom.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
    ])
    return root
  }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard rows.indices.contains(row) else { return nil }
    let item = rows[row]
    switch tableColumn?.identifier.rawValue {
    case "app":
      return textCell(item.displayName)
    case "process":
      return textCell(item.processName.isEmpty ? URL(fileURLWithPath: item.processPath).lastPathComponent : item.processName)
    case "outbound":
      let popup = NSPopUpButton(frame: .zero, pullsDown: false)
      OutboundMenu.populate(popup, profiles: profiles)
      if let sel = popup.itemArray.first(where: { $0.tag == item.outboundID }) {
        popup.select(sel)
      }
      popup.tag = row
      popup.target = self
      popup.action = #selector(outboundChanged(_:))
      return popup
    default:
      return nil
    }
  }

  @objc private func outboundChanged(_ sender: NSPopUpButton) {
    let row = sender.tag
    guard rows.indices.contains(row) else { return }
    rows[row].outboundID = sender.selectedItem?.tag ?? OutboundSentinel.proxy.rawValue
  }

  @objc private func addCommon() {
    let menu = NSMenu(title: "Common apps")
    for app in MacAppPicker.commonApps {
      let item = NSMenuItem(title: app.displayName, action: #selector(insertCommon(_:)), keyEquivalent: "")
      item.representedObject = app
      item.target = self
      menu.addItem(item)
    }
    let point = NSPoint(x: 0, y: addCommonButton.bounds.height + 2)
    menu.popUp(positioning: nil, at: point, in: addCommonButton)
  }

  @objc private func insertCommon(_ sender: NSMenuItem) {
    guard let app = sender.representedObject as? MacAppPicker.ResolvedApp else { return }
    append(app)
  }

  @objc private func browseApp() {
    MacAppPicker.pickApp(from: self) { [weak self] app in
      guard let self, let app else { return }
      self.append(app)
    }
  }

  private func append(_ app: MacAppPicker.ResolvedApp) {
    if rows.contains(where: { $0.processName == app.executableName || $0.processPath == app.executablePath }) {
      return
    }
    rows.append(Row(
      displayName: app.displayName,
      processName: app.executableName,
      processPath: app.executablePath,
      outboundID: OutboundSentinel.proxy.rawValue
    ))
    table.reloadData()
  }

  @objc private func removeSelected() {
    let row = table.selectedRow
    guard rows.indices.contains(row) else { return }
    rows.remove(at: row)
    table.reloadData()
  }

  @objc private func okSheet() {
    let rules = rows.enumerated().map { idx, row in
      RouteRule.appRule(
        appName: row.displayName,
        processName: row.processName,
        processPath: row.processPath.isEmpty ? nil : row.processPath,
        outboundID: row.outboundID,
        order: idx
      )
    }
    onSave(rules)
    sheetParent?.endSheet(self, returnCode: .OK)
  }

  @objc private func cancelSheet() {
    sheetParent?.endSheet(self, returnCode: .cancel)
  }

  private func textCell(_ text: String) -> NSView {
    let tf = NSTextField(labelWithString: text)
    tf.lineBreakMode = .byTruncatingMiddle
    return tf
  }
}

// MARK: - macOS app picker

enum MacAppPicker {
  struct ResolvedApp {
    var displayName: String
    var executableName: String
    var executablePath: String
  }

  static let commonApps: [ResolvedApp] = {
    let candidates: [(String, String)] = [
      ("Safari", "/Applications/Safari.app"),
      ("Google Chrome", "/Applications/Google Chrome.app"),
      ("Firefox", "/Applications/Firefox.app"),
      ("Telegram", "/Applications/Telegram.app"),
      ("Discord", "/Applications/Discord.app"),
      ("Slack", "/Applications/Slack.app"),
      ("Spotify", "/Applications/Spotify.app"),
      ("Mail", "/System/Applications/Mail.app"),
      ("Cursor", "/Applications/Cursor.app"),
      ("Terminal", "/System/Applications/Utilities/Terminal.app"),
    ]
    return candidates.compactMap { name, path in
      resolveApp(at: URL(fileURLWithPath: path), displayName: name)
    }
  }()

  /// Presents an app picker as a sheet on `window`.
  /// Must not use `runModal()` while a routing sheet is already up — that traps (EXC_BREAKPOINT).
  static func pickApp(from window: NSWindow, completion: @escaping (ResolvedApp?) -> Void) {
    let deliver: (ResolvedApp?) -> Void = { result in
      if Thread.isMainThread {
        completion(result)
      } else {
        DispatchQueue.main.async { completion(result) }
      }
    }

    let present = {
      guard canPresentUserSelectedOpenPanel() else {
        NSLog("[MacAppPicker] Refusing NSOpenPanel — missing user-selected file read entitlement under App Sandbox")
        alertOpenPanelUnavailable(on: window)
        deliver(nil)
        return
      }

      let panel = NSOpenPanel()
      panel.allowedContentTypes = [.application]
      panel.allowsMultipleSelection = false
      panel.canChooseDirectories = false
      panel.canChooseFiles = true
      panel.treatsFilePackagesAsDirectories = false
      panel.directoryURL = URL(fileURLWithPath: "/Applications")
      panel.message = "Choose an app to match by process name / path"

      let finish: (NSApplication.ModalResponse) -> Void = { response in
        guard response == .OK, let url = panel.url else {
          deliver(nil)
          return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
          if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let fallbackName = url.deletingPathExtension().lastPathComponent
        guard let resolved = resolveApp(at: url, displayName: fallbackName) else {
          NSLog("[MacAppPicker] Failed to resolve selected app at %@", url.path)
          alertCouldNotResolveApp(on: window, path: url.path)
          deliver(nil)
          return
        }
        deliver(resolved)
      }

      // Nest on the given window (works when caller is already a sheet).
      if window.isVisible {
        panel.beginSheetModal(for: window, completionHandler: finish)
      } else if let key = NSApp.keyWindow ?? NSApp.mainWindow {
        panel.beginSheetModal(for: key, completionHandler: finish)
      } else {
        // Last resort: non-blocking app-modal (never runModal over an existing sheet).
        panel.begin(completionHandler: finish)
      }
    }

    if Thread.isMainThread {
      present()
    } else {
      DispatchQueue.main.async(execute: present)
    }
  }

  /// Sandboxed apps need `com.apple.security.files.user-selected.read-only` (or read-write)
  /// for NSOpenPanel; without it AppKit logs failure and may leave the UI stuck.
  private static func canPresentUserSelectedOpenPanel() -> Bool {
    guard let task = SecTaskCreateFromSelf(nil) else { return true }
    var error: Unmanaged<CFError>?
    let sandboxValue = SecTaskCopyValueForEntitlement(
      task,
      "com.apple.security.app-sandbox" as CFString,
      &error
    )
    error?.release()
    error = nil
    let sandboxed = (sandboxValue as? Bool) ?? false
    guard sandboxed else { return true }

    if entitlementEnabled(task, "com.apple.security.files.user-selected.read-only") { return true }
    if entitlementEnabled(task, "com.apple.security.files.user-selected.read-write") { return true }
    return false
  }

  private static func entitlementEnabled(_ task: SecTask, _ key: String) -> Bool {
    var error: Unmanaged<CFError>?
    let value = SecTaskCopyValueForEntitlement(task, key as CFString, &error)
    error?.release()
    return (value as? Bool) ?? false
  }

  private static func alertOpenPanelUnavailable(on window: NSWindow) {
    let alert = NSAlert()
    alert.messageText = "Cannot Browse Apps"
    alert.informativeText =
      "The file picker could not be opened because this build is missing the User Selected File Read sandbox entitlement. Rebuild/re-sign Time2VPN with that entitlement, or pick a common app from the menu instead."
    alert.alertStyle = .warning
    alert.addButton(withTitle: "OK")
    if window.isVisible {
      alert.beginSheetModal(for: window)
    } else {
      alert.runModal()
    }
  }

  private static func alertCouldNotResolveApp(on window: NSWindow, path: String) {
    let alert = NSAlert()
    alert.messageText = "Could Not Read App"
    alert.informativeText = "Failed to resolve the selected app at \(path)."
    alert.alertStyle = .warning
    alert.addButton(withTitle: "OK")
    if window.isVisible {
      alert.beginSheetModal(for: window)
    } else {
      alert.runModal()
    }
  }

  static func resolveApp(at url: URL, displayName: String) -> ResolvedApp? {
    guard FileManager.default.fileExists(atPath: url.path) else {
      NSLog("[MacAppPicker] App path does not exist: %@", url.path)
      return nil
    }
    let bundle = Bundle(url: url)
    let execName: String
    if let name = bundle?.executableURL?.lastPathComponent, !name.isEmpty {
      execName = name
    } else {
      execName = url.deletingPathExtension().lastPathComponent
    }
    guard !execName.isEmpty else {
      NSLog("[MacAppPicker] Empty executable name for %@", url.path)
      return nil
    }
    let execPath = bundle?.executableURL?.path
      ?? url.appendingPathComponent("Contents/MacOS/\(execName)").path
    let resolvedName: String = {
      if let bundleName = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String,
         !bundleName.isEmpty {
        return bundleName
      }
      return displayName
    }()
    return ResolvedApp(displayName: resolvedName, executableName: execName, executablePath: execPath)
  }
}

// MARK: - Add rule-set sheet

private final class RuleSetURLSheet: NSWindow {
  private var tagField: NSTextField!
  private var urlField: NSTextField!
  private let onSave: (String, String) -> Void

  init(onSave: @escaping (String, String) -> Void) {
    self.onSave = onSave
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 160),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    title = "Add remote rule-set"
    isReleasedWhenClosed = false
    contentView = build()
  }

  private func build() -> NSView {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 160))
    tagField = NSTextField(string: "")
    tagField.placeholderString = "geosite-cn"
    urlField = NSTextField(string: "")
    urlField.placeholderString = "https://raw.githubusercontent.com/…/name.srs"
    urlField.delegate = self

    let stack = NSStackView(views: [
      labeled("Tag", tagField),
      labeled("URL", urlField),
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false

    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelSheet))
    let ok = NSButton(title: "Add", target: self, action: #selector(okSheet))
    cancel.bezelStyle = .rounded
    ok.bezelStyle = .rounded
    ok.keyEquivalent = "\r"
    let buttons = NSStackView(views: [NSView(), cancel, ok])
    buttons.orientation = .horizontal
    buttons.spacing = 8
    buttons.translatesAutoresizingMaskIntoConstraints = false

    root.addSubview(stack)
    root.addSubview(buttons)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      buttons.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 16),
      buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
      tagField.widthAnchor.constraint(equalToConstant: 400),
      urlField.widthAnchor.constraint(equalToConstant: 400),
    ])
    return root
  }

  @objc private func okSheet() {
    var tag = tagField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let url = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !url.isEmpty else { return }
    if tag.isEmpty {
      tag = RuleSetDefaults.suggestedTag(forRemoteURL: url)
    }
    onSave(tag, url)
    sheetParent?.endSheet(self, returnCode: .OK)
  }

  @objc private func cancelSheet() {
    sheetParent?.endSheet(self, returnCode: .cancel)
  }

  private func labeled(_ title: String, _ control: NSView) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.widthAnchor.constraint(equalToConstant: 40).isActive = true
    let row = NSStackView(views: [label, control])
    row.orientation = .horizontal
    row.spacing = 8
    return row
  }
}

extension RuleSetURLSheet: NSTextFieldDelegate {
  func controlTextDidChange(_ obj: Notification) {
    guard let field = obj.object as? NSTextField, field === urlField else { return }
    if tagField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      tagField.placeholderString = RuleSetDefaults.suggestedTag(forRemoteURL: field.stringValue)
    }
  }
}
