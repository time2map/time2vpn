import AppKit

/// Shared palette + typography for Time2VPN.
/// Forces dark Aqua so semantic NSColor labels resolve correctly while keeping a
/// Happ-like teal accent (portable toward a future shared SwiftUI / iOS shell).
enum HomeTheme {
  static let appearance = NSAppearance(named: .darkAqua)!

  // MARK: Spacing (HIG-friendly content margins)

  static let margin: CGFloat = 20
  static let marginCompact: CGFloat = 16
  static let sectionSpacing: CGFloat = 20
  static let minHitTarget: CGFloat = 44

  // MARK: Semantic colors (resolved under `appearance`)

  static var windowBackground: NSColor { .windowBackgroundColor }
  static var panelBackground: NSColor { .controlBackgroundColor }
  static var elevatedBackground: NSColor { .textBackgroundColor }
  static var border: NSColor { .separatorColor }
  static var primaryText: NSColor { .labelColor }
  static var secondaryText: NSColor { .secondaryLabelColor }
  static var tertiaryText: NSColor { .tertiaryLabelColor }
  static var tabInactive: NSColor { .tertiaryLabelColor }

  static let logBackground = NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.10, alpha: 1)
  static let logText = NSColor(calibratedRed: 0.70, green: 0.78, blue: 0.68, alpha: 1)

  /// Soft teal — product accent (not system purple).
  static let accent = NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.56, alpha: 1)
  /// Затемнённый акцент для заливки крупных кнопок: на светлом акценте
  /// белый текст давал контраст ~2:1 и не читался.
  static let accentDeep = NSColor(calibratedRed: 0.10, green: 0.50, blue: 0.36, alpha: 1)
  static let dangerDeep = NSColor(calibratedRed: 0.72, green: 0.22, blue: 0.20, alpha: 1)
  static let accentMuted = NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.56, alpha: 0.18)
  static let danger = NSColor(calibratedRed: 0.88, green: 0.36, blue: 0.34, alpha: 1)
  static let dangerMuted = NSColor(calibratedRed: 0.88, green: 0.36, blue: 0.34, alpha: 0.18)
  static let pressOverlay = NSColor(calibratedWhite: 0, alpha: 0.22)

  static func applyAppearance(to window: NSWindow) {
    window.appearance = appearance
    window.backgroundColor = windowBackground
  }

  /// Resolve dynamic colors for CALayer (layers do not auto-update with appearance).
  static func cgColor(_ color: NSColor) -> CGColor {
    var resolved: CGColor = color.cgColor
    appearance.performAsCurrentDrawingAppearance {
      resolved = color.cgColor
    }
    return resolved
  }

  // MARK: Typography (Dynamic Type–aware preferred fonts)

  enum TextStyle {
    case largeTitle
    case title1
    case title2
    case title3
    case headline
    case body
    case callout
    case subheadline
    case footnote
    case caption1
    case caption2

    var font: NSFont {
      let style: NSFont.TextStyle
      switch self {
      case .largeTitle: style = .largeTitle
      case .title1: style = .title1
      case .title2: style = .title2
      case .title3: style = .title3
      case .headline: style = .headline
      case .body: style = .body
      case .callout: style = .callout
      case .subheadline: style = .subheadline
      case .footnote: style = .footnote
      case .caption1: style = .caption1
      case .caption2: style = .caption2
      }
      return NSFont.preferredFont(forTextStyle: style)
    }

    func font(weight: NSFont.Weight) -> NSFont {
      NSFont.systemFont(ofSize: font.pointSize, weight: weight)
    }
  }

  static func label(_ text: String, style: TextStyle, weight: NSFont.Weight? = nil) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = weight.map { style.font(weight: $0) } ?? style.font
    field.textColor = primaryText
    field.lineBreakMode = .byTruncatingTail
    return field
  }
}

// MARK: - Connect control

/// Circular Connect / Stop control with clear idle, pressed, busy, and disabled states.
final class ConnectCircleButton: NSButton {
  enum Mode {
    case connect
    case stop
    case busy
  }

  private(set) var mode: Mode = .connect
  private let spinner = NSProgressIndicator()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    commonInit()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func commonInit() {
    bezelStyle = .regularSquare
    isBordered = false
    setButtonType(.momentaryChange)
    focusRingType = .exterior
    font = HomeTheme.TextStyle.headline.font(weight: .semibold)
    wantsLayer = true
    layer?.cornerRadius = 44
    layer?.masksToBounds = true

    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    spinner.translatesAutoresizingMaskIntoConstraints = false
    addSubview(spinner)
    NSLayoutConstraint.activate([
      spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
      spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])

    setMode(.connect, enabled: true)
  }

  override var intrinsicContentSize: NSSize {
    NSSize(width: 88, height: 88)
  }

  func setMode(_ mode: Mode, enabled: Bool) {
    self.mode = mode
    isEnabled = enabled
    alphaValue = enabled ? 1 : 0.45

    switch mode {
    case .connect:
      title = "Connect"
      contentTintColor = .white
      // Затемнённый акцент: на светлом зелёном белый текст почти не читался.
      layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.accentDeep)
      spinner.stopAnimation(nil)
      spinner.isHidden = true
      toolTip = "Connect VPN"
      setAccessibilityLabel("Connect")
      setAccessibilityHelp("Starts the VPN tunnel with the selected profile.")
    case .stop:
      title = "Stop"
      contentTintColor = .white
      layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.dangerDeep)
      spinner.stopAnimation(nil)
      spinner.isHidden = true
      toolTip = "Disconnect VPN"
      setAccessibilityLabel("Stop")
      setAccessibilityHelp("Stops the active VPN tunnel.")
    case .busy:
      title = ""
      contentTintColor = HomeTheme.secondaryText
      layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.elevatedBackground)
      spinner.isHidden = false
      spinner.startAnimation(nil)
      toolTip = "Working…"
      setAccessibilityLabel("Working")
      setAccessibilityHelp("Connection state is changing.")
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard isHighlighted, isEnabled, mode != .busy else { return }
    HomeTheme.pressOverlay.setFill()
    bounds.fill()
  }
}

// MARK: - Tab item

final class TabBarItemButton: NSButton {
  var isTabSelected = false {
    didSet { refreshAppearance() }
  }

  private let selectionPill = NSView()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    commonInit()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func commonInit() {
    bezelStyle = .regularSquare
    isBordered = false
    imagePosition = .imageAbove
    font = HomeTheme.TextStyle.caption1.font(weight: .medium)
    focusRingType = .exterior
    setButtonType(.momentaryChange)
    wantsLayer = true

    selectionPill.wantsLayer = true
    selectionPill.layer?.cornerRadius = 10
    selectionPill.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.accentMuted)
    selectionPill.translatesAutoresizingMaskIntoConstraints = false
    selectionPill.isHidden = true
    addSubview(selectionPill, positioned: .below, relativeTo: nil)
    NSLayoutConstraint.activate([
      selectionPill.centerXAnchor.constraint(equalTo: centerXAnchor),
      selectionPill.centerYAnchor.constraint(equalTo: centerYAnchor),
      selectionPill.widthAnchor.constraint(equalTo: widthAnchor, constant: -8),
      selectionPill.heightAnchor.constraint(equalToConstant: 48),
    ])

    setAccessibilityRole(.radioButton)
  }

  func configure(title: String, symbol: String) {
    self.title = title
    image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    setAccessibilityLabel(title)
    refreshAppearance()
  }

  private func refreshAppearance() {
    let selected = isTabSelected
    contentTintColor = selected ? HomeTheme.accent : HomeTheme.tabInactive
    font = HomeTheme.TextStyle.caption1.font(weight: selected ? .semibold : .medium)
    selectionPill.isHidden = !selected
    setAccessibilityValue(selected ? NSNumber(value: true) : NSNumber(value: false))
  }

  override var intrinsicContentSize: NSSize {
    NSSize(width: 72, height: HomeTheme.minHitTarget + 8)
  }
}

// MARK: - Profile card (button affordance)

/// Full-width profile summary that looks like a Settings row and behaves as a button.
final class ProfileCardButton: NSButton {
  private let nameLabel = HomeTheme.label("No profile", style: .headline)
  private let detailLabel = HomeTheme.label("Add or import a server", style: .caption1)
  private let routeLabel = HomeTheme.label("", style: .caption2)

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    commonInit()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func commonInit() {
    title = ""
    bezelStyle = .regularSquare
    isBordered = false
    setButtonType(.momentaryChange)
    focusRingType = .exterior
    wantsLayer = true
    layer?.cornerRadius = 14
    layer?.borderWidth = 1
    layer?.masksToBounds = true
    translatesAutoresizingMaskIntoConstraints = false

    nameLabel.lineBreakMode = .byWordWrapping
    nameLabel.maximumNumberOfLines = 2
    nameLabel.cell?.wraps = true
    nameLabel.isEditable = false
    nameLabel.refusesFirstResponder = true
    detailLabel.textColor = HomeTheme.secondaryText
    detailLabel.lineBreakMode = .byTruncatingMiddle
    detailLabel.refusesFirstResponder = true
    routeLabel.textColor = HomeTheme.tertiaryText
    routeLabel.lineBreakMode = .byTruncatingMiddle
    routeLabel.refusesFirstResponder = true

    let chevron = NSImageView(
      image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)!
    )
    chevron.contentTintColor = HomeTheme.tertiaryText
    chevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)

    let text = NSStackView(views: [nameLabel, detailLabel, routeLabel])
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 2

    let row = NSStackView(views: [text, NSView(), chevron])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.translatesAutoresizingMaskIntoConstraints = false
    // Let clicks fall through to the button.
    row.isHidden = false
    for sub in [nameLabel, detailLabel, routeLabel, chevron, text, row] as [NSView] {
      sub.wantsLayer = false
    }

    addSubview(row)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(greaterThanOrEqualToConstant: HomeTheme.minHitTarget + 16),
      row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
    ])

    setAccessibilityRole(.button)
    setAccessibilityLabel("Active profile")
    setAccessibilityHelp("Opens the Profiles list to choose a server.")
    layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.elevatedBackground)
    layer?.borderColor = HomeTheme.cgColor(HomeTheme.border)
  }

  func configure(name: String, detail: String, route: String) {
    nameLabel.stringValue = name
    detailLabel.stringValue = detail
    routeLabel.stringValue = route
    routeLabel.isHidden = route.isEmpty
    toolTip = "\(name) — choose profile"
    setAccessibilityLabel("Active profile: \(name)")
  }

  override func draw(_ dirtyRect: NSRect) {
    let pressed = isHighlighted
    layer?.backgroundColor = HomeTheme.cgColor(pressed ? HomeTheme.accentMuted : HomeTheme.elevatedBackground)
    layer?.borderColor = HomeTheme.cgColor(pressed ? HomeTheme.accent : HomeTheme.border)
    // Subviews draw themselves; skip default button chrome.
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHiddenOrHasHiddenAncestor, isEnabled else { return nil }
    let local = convert(point, from: superview)
    return bounds.contains(local) ? self : nil
  }
}

// MARK: - Empty state

final class EmptyStateView: NSView {
  private let titleLabel: NSTextField
  private let messageLabel: NSTextField
  private let actionButton: NSButton

  init(symbol: String, title: String, message: String, actionTitle: String, target: AnyObject?, action: Selector) {
    titleLabel = HomeTheme.label(title, style: .title3, weight: .semibold)
    messageLabel = HomeTheme.label(message, style: .body)
    actionButton = NSButton(title: actionTitle, target: target, action: action)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    icon.contentTintColor = HomeTheme.tertiaryText
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 36, weight: .regular)
    icon.translatesAutoresizingMaskIntoConstraints = false

    titleLabel.alignment = .center
    messageLabel.alignment = .center
    messageLabel.textColor = HomeTheme.secondaryText
    messageLabel.lineBreakMode = .byWordWrapping
    messageLabel.maximumNumberOfLines = 3
    messageLabel.preferredMaxLayoutWidth = 280

    actionButton.bezelStyle = .rounded
    actionButton.font = HomeTheme.TextStyle.body.font(weight: .semibold)
    actionButton.contentTintColor = HomeTheme.accent
    actionButton.focusRingType = .exterior

    let stack = NSStackView(views: [icon, titleLabel, messageLabel, actionButton])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 10
    stack.setCustomSpacing(14, after: icon)
    stack.setCustomSpacing(16, after: messageLabel)
    stack.translatesAutoresizingMaskIntoConstraints = false

    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: HomeTheme.margin),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -HomeTheme.margin),
      icon.widthAnchor.constraint(equalToConstant: 44),
      icon.heightAnchor.constraint(equalToConstant: 44),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
