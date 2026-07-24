import AppKit

/// Add / Edit profile form (embedded in main window).
final class ProfileEditorViewController: NSViewController {
  enum Mode {
    case add(groupID: Int)
    case edit(VPNProfile)
  }

  private let mode: Mode
  private let onSave: (VPNProfile) -> Void
  private let onClose: (() -> Void)?

  private var typePopup: NSPopUpButton!
  private var nameField: NSTextField!
  private var routePopup: NSPopUpButton!
  private var serverField: NSTextField!
  private var portField: NSTextField!
  private var uuidField: NSTextField!
  private var passwordField: NSSecureTextField!
  private var methodField: NSTextField!
  private var usernameField: NSTextField!
  private var flowField: NSTextField!
  private var sniField: NSTextField!
  private var realityPublicKeyField: NSTextField!
  private var realityShortIdField: NSTextField!
  private var fingerprintField: NSTextField!
  private var transportField: NSTextField!
  private var hostField: NSTextField!
  private var pathField: NSTextField!
  private var tlsCheckbox: NSButton!
  private var insecureCheckbox: NSButton!
  private var shareLinkField: NSTextField!
  private var formStack: NSStackView!

  init(mode: Mode, onSave: @escaping (VPNProfile) -> Void, onClose: (() -> Void)? = nil) {
    self.mode = mode
    self.onSave = onSave
    self.onClose = onClose
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  var navigationTitle: String {
    switch mode {
    case .add: return "Add Profile"
    case .edit: return "Edit Profile"
    }
  }

  override func loadView() {
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.windowBackground)

    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.translatesAutoresizingMaskIntoConstraints = false

    let content = buildForm()
    content.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = content

    let clip = scroll.contentView
    NSLayoutConstraint.activate([
      content.topAnchor.constraint(equalTo: clip.topAnchor),
      content.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      content.widthAnchor.constraint(equalTo: clip.widthAnchor),
    ])

    root.addSubview(scroll)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: root.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])
    view = root
    populate()
  }

  private func buildForm() -> NSView {
    let root = NSView()

    shareLinkField = makeField(placeholder: "Paste ss:// / vless:// / trojan:// / hy2:// … then Apply")
    let applyLink = NSButton(title: "Apply Link", target: self, action: #selector(applyShareLink))
    applyLink.bezelStyle = .rounded

    typePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    for t in ProxyType.allCases {
      typePopup.addItem(withTitle: t.displayName)
      typePopup.lastItem?.representedObject = t.rawValue
    }
    typePopup.target = self
    typePopup.action = #selector(typeChanged)

    nameField = makeField(placeholder: "Display name")
    routePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    populateRoutePopup(selectedID: nil)
    serverField = makeField(placeholder: "server.example.com")
    portField = makeField(placeholder: "443")
    uuidField = makeField(placeholder: "UUID")
    passwordField = NSSecureTextField(string: "")
    passwordField.placeholderString = "Password"
    methodField = makeField(placeholder: "aes-128-gcm")
    usernameField = makeField(placeholder: "Username")
    flowField = makeField(placeholder: "xtls-rprx-vision (optional)")
    sniField = makeField(placeholder: "SNI")
    realityPublicKeyField = makeField(placeholder: "REALITY public key (pbk)")
    realityShortIdField = makeField(placeholder: "short_id (sid)")
    fingerprintField = makeField(placeholder: "chrome / firefox / …")
    transportField = makeField(placeholder: "ws / grpc / http (optional)")
    hostField = makeField(placeholder: "Host header")
    pathField = makeField(placeholder: "Path")
    tlsCheckbox = NSButton(checkboxWithTitle: "TLS", target: nil, action: nil)
    insecureCheckbox = NSButton(checkboxWithTitle: "Allow insecure", target: nil, action: nil)

    formStack = NSStackView(views: [
      labeled("Share link", row(shareLinkField, applyLink)),
      labeled("Type", typePopup),
      labeled("Name", nameField),
      labeled("Routing", routePopup),
      labeled("Server", serverField),
      labeled("Port", portField),
      labeled("UUID", uuidField),
      labeled("Password", passwordField),
      labeled("Method", methodField),
      labeled("Username", usernameField),
      labeled("Flow", flowField),
      labeled("TLS / SNI", row(tlsCheckbox, sniField)),
      labeled("Reality pbk", realityPublicKeyField),
      labeled("Reality sid", realityShortIdField),
      labeled("uTLS fp", fingerprintField),
      labeled("Insecure", insecureCheckbox),
      labeled("Transport", transportField),
      labeled("Host", hostField),
      labeled("Path", pathField),
    ])
    formStack.orientation = .vertical
    formStack.alignment = .leading
    formStack.spacing = 8
    formStack.translatesAutoresizingMaskIntoConstraints = false

    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
    cancel.bezelStyle = .rounded
    let save = NSButton(title: "Save", target: self, action: #selector(save))
    save.bezelStyle = .rounded
    save.keyEquivalent = "\r"
    let buttons = NSStackView(views: [NSView(), cancel, save])
    buttons.orientation = .horizontal
    buttons.spacing = 8
    buttons.translatesAutoresizingMaskIntoConstraints = false

    root.addSubview(formStack)
    root.addSubview(buttons)
    NSLayoutConstraint.activate([
      formStack.topAnchor.constraint(equalTo: root.topAnchor, constant: HomeTheme.marginCompact),
      formStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      formStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      buttons.topAnchor.constraint(equalTo: formStack.bottomAnchor, constant: HomeTheme.marginCompact),
      buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -HomeTheme.marginCompact),
      shareLinkField.widthAnchor.constraint(greaterThanOrEqualToConstant: 280),
      nameField.widthAnchor.constraint(equalToConstant: 360),
      serverField.widthAnchor.constraint(equalToConstant: 360),
      portField.widthAnchor.constraint(equalToConstant: 120),
    ])
    return root
  }

  private func populate() {
    let profile: VPNProfile?
    switch mode {
    case .add:
      profile = nil
      selectType(.vless)
      populateRoutePopup(selectedID: nil)
    case .edit(let p):
      profile = p
      selectType(p.type)
      populateRoutePopup(selectedID: p.routeProfileID)
    }
    guard let profile else {
      refreshFieldVisibility()
      return
    }
    nameField.stringValue = profile.name
    applyOutbound(profile.outbound)
    refreshFieldVisibility()
  }

  /// Tag `0` = inherit app default route; positive tags are route profile IDs.
  private func populateRoutePopup(selectedID: Int?) {
    routePopup.removeAllItems()
    let defaultName = ProfileStore.shared.selectedRoute?.name ?? "—"
    routePopup.addItem(withTitle: "Default (\(defaultName))")
    routePopup.lastItem?.tag = 0
    for route in ProfileStore.shared.routeProfiles {
      routePopup.addItem(withTitle: route.name)
      routePopup.lastItem?.tag = route.id
    }
    if let selectedID,
       let item = routePopup.itemArray.first(where: { $0.tag == selectedID })
    {
      routePopup.select(item)
    } else {
      routePopup.selectItem(at: 0)
    }
  }

  private var selectedRouteProfileID: Int? {
    let tag = routePopup.selectedItem?.tag ?? 0
    return tag == 0 ? nil : tag
  }

  private func applyOutbound(_ o: OutboundConfig) {
    serverField.stringValue = o.server
    portField.stringValue = "\(o.serverPort)"
    uuidField.stringValue = o.uuid
    passwordField.stringValue = o.password
    methodField.stringValue = o.method
    usernameField.stringValue = o.username
    flowField.stringValue = o.flow
    sniField.stringValue = o.sni
    realityPublicKeyField.stringValue = o.realityPublicKey
    realityShortIdField.stringValue = o.realityShortId
    fingerprintField.stringValue = o.fingerprint
    transportField.stringValue = o.transport
    hostField.stringValue = o.host
    pathField.stringValue = o.path
    tlsCheckbox.state = o.tlsEnabled ? .on : .off
    insecureCheckbox.state = o.insecure ? .on : .off
  }

  private func selectType(_ type: ProxyType) {
    if let idx = ProxyType.allCases.firstIndex(of: type) {
      typePopup.selectItem(at: idx)
    }
  }

  private var currentType: ProxyType {
    let raw = typePopup.selectedItem?.representedObject as? String ?? ProxyType.vless.rawValue
    return ProxyType(rawValue: raw) ?? .vless
  }

  @objc private func typeChanged() {
    refreshFieldVisibility()
  }

  private func refreshFieldVisibility() {
    let t = currentType
    setRowVisible(uuidField, t == .vmess || t == .vless)
    setRowVisible(passwordField, t == .shadowsocks || t == .trojan || t == .socks || t == .http || t == .hysteria2)
    setRowVisible(methodField, t == .shadowsocks)
    setRowVisible(usernameField, t == .socks || t == .http)
    setRowVisible(flowField, t == .vless)
    setRowVisible(realityPublicKeyField, t == .vless || t == .trojan || t == .vmess)
    setRowVisible(realityShortIdField, t == .vless || t == .trojan || t == .vmess)
    setRowVisible(fingerprintField, t == .vless || t == .trojan || t == .vmess)
    setRowVisible(transportField, t == .vmess || t == .vless || t == .trojan)
    setRowVisible(hostField, t == .vmess || t == .vless || t == .trojan)
    setRowVisible(pathField, t == .vmess || t == .vless || t == .trojan)
  }

  private func setRowVisible(_ field: NSView, _ visible: Bool) {
    var view: NSView? = field
    while let v = view {
      if formStack.views.contains(v) {
        v.isHidden = !visible
        return
      }
      view = v.superview
    }
  }

  @objc private func applyShareLink() {
    let text = shareLinkField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    let gid: Int
    switch mode {
    case .add(let groupID): gid = groupID
    case .edit(let p): gid = p.gid
    }
    do {
      let parsed = try ShareLinkParser.parse(text, defaultGroupID: gid)
      guard let first = parsed.first else { return }
      selectType(first.type)
      nameField.stringValue = first.name
      applyOutbound(first.outbound)
      refreshFieldVisibility()
    } catch {
      showAlert(error)
    }
  }

  @objc private func save() {
    let type = currentType
    var outbound = OutboundConfig.blank(type)
    outbound.server = serverField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.serverPort = Int(portField.stringValue) ?? outbound.serverPort
    outbound.uuid = uuidField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.password = passwordField.stringValue
    outbound.method = methodField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.username = usernameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.flow = flowField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.sni = sniField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.realityPublicKey = realityPublicKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.realityShortId = realityShortIdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.fingerprint = fingerprintField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.transport = transportField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.host = hostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.path = pathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    outbound.tlsEnabled = tlsCheckbox.state == .on || outbound.usesReality
    outbound.insecure = insecureCheckbox.state == .on
    if outbound.usesReality, outbound.security == "auto" {
      outbound.security = "reality"
    }

    let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else {
      showAlert(ShareLinkParser.ParseError(message: "Name is required"))
      return
    }
    guard !outbound.server.isEmpty else {
      showAlert(ShareLinkParser.ParseError(message: "Server is required"))
      return
    }

    let profile: VPNProfile
    switch mode {
    case .add(let gid):
      profile = VPNProfile(
        id: 0,
        gid: gid,
        name: name,
        type: type,
        outbound: outbound,
        latencyMs: nil,
        speedMbps: nil,
        speedUploadMbps: nil,
        traffic: "—",
        routeProfileID: selectedRouteProfileID
      )
    case .edit(let existing):
      profile = VPNProfile(
        id: existing.id,
        gid: existing.gid,
        name: name,
        type: type,
        outbound: outbound,
        latencyMs: existing.latencyMs,
        speedMbps: existing.speedMbps,
        speedUploadMbps: existing.speedUploadMbps,
        traffic: existing.traffic,
        routeProfileID: selectedRouteProfileID
      )
    }
    onSave(profile)
    onClose?()
  }

  @objc private func cancel() {
    onClose?()
  }

  private func makeField(placeholder: String) -> NSTextField {
    let f = NSTextField(string: "")
    f.placeholderString = placeholder
    f.isEditable = true
    f.isBordered = true
    f.bezelStyle = .squareBezel
    return f
  }

  private func labeled(_ title: String, _ control: NSView) -> NSView {
    let label = HomeTheme.label(title, style: .caption1, weight: .medium)
    label.textColor = HomeTheme.secondaryText
    label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    label.widthAnchor.constraint(equalToConstant: 90).isActive = true
    let row = NSStackView(views: [label, control])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    return row
  }

  private func row(_ views: NSView...) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .horizontal
    s.spacing = 8
    s.alignment = .centerY
    return s
  }

  private func showAlert(_ error: Error) {
    guard let window = view.window else { return }
    let alert = NSAlert(error: error)
    alert.beginSheetModal(for: window)
  }
}
