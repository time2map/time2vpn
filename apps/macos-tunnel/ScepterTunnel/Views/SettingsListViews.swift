import AppKit

// MARK: - Scroll document (Auto Layout–safe)

/// Flipped document host for `NSScrollView`.
/// Assigning `documentView` resets `translatesAutoresizingMaskIntoConstraints`; this helper
/// re-asserts Auto Layout and pins width to the clip view so content never collapses into a
/// trailing icon strip (classic AppKit scroll + stack bug).
final class SettingsScrollDocumentView: NSView {
  override var isFlipped: Bool { true }
}

enum SettingsScrollLayout {
  /// Max readable content width on wide windows (System Settings–like).
  static let maxContentWidth: CGFloat = 640

  /// Installs `content` inside a vertically scrolling view that always fills the clip width.
  static func install(
    content: NSView,
    in scrollView: NSScrollView,
    horizontalInset: CGFloat = HomeTheme.margin,
    topInset: CGFloat = 8,
    bottomInset: CGFloat = 24
  ) {
    let document = SettingsScrollDocumentView()
    content.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(content)

    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.documentView = document

    // `documentView` assignment flips this back to `true` — must reset.
    document.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false

    let clip = scrollView.contentView
    let leadingEq = content.leadingAnchor.constraint(
      equalTo: document.leadingAnchor, constant: horizontalInset
    )
    leadingEq.priority = .defaultHigh
    let trailingEq = content.trailingAnchor.constraint(
      equalTo: document.trailingAnchor, constant: -horizontalInset
    )
    trailingEq.priority = .defaultHigh

    NSLayoutConstraint.activate([
      document.topAnchor.constraint(equalTo: clip.topAnchor),
      document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      document.widthAnchor.constraint(equalTo: clip.widthAnchor),

      content.topAnchor.constraint(equalTo: document.topAnchor, constant: topInset),
      content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -bottomInset),
      content.centerXAnchor.constraint(equalTo: document.centerXAnchor),
      content.widthAnchor.constraint(lessThanOrEqualToConstant: maxContentWidth),
      content.leadingAnchor.constraint(
        greaterThanOrEqualTo: document.leadingAnchor, constant: horizontalInset
      ),
      content.trailingAnchor.constraint(
        lessThanOrEqualTo: document.trailingAnchor, constant: -horizontalInset
      ),
      leadingEq,
      trailingEq,
    ])
  }
}

// MARK: - Section

/// Inset-grouped settings section: header + rounded card of full-width rows (System Settings–like).
final class SettingsSectionView: NSView {
  private let card = NSView()
  private let rowsStack = NSStackView()

  init(header: String, rows: [SettingsRowView]) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    setContentHuggingPriority(.defaultLow, for: .horizontal)
    setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

    let headerLabel = HomeTheme.label(header.uppercased(), style: .caption1, weight: .semibold)
    headerLabel.textColor = HomeTheme.secondaryText
    headerLabel.translatesAutoresizingMaskIntoConstraints = false
    headerLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

    card.wantsLayer = true
    card.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.elevatedBackground)
    card.layer?.cornerRadius = 12
    card.layer?.borderWidth = 1
    card.layer?.borderColor = HomeTheme.cgColor(HomeTheme.border)
    card.translatesAutoresizingMaskIntoConstraints = false

    rowsStack.orientation = .vertical
    rowsStack.alignment = .leading
    rowsStack.spacing = 0
    rowsStack.distribution = .fill
    rowsStack.translatesAutoresizingMaskIntoConstraints = false
    rowsStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
    rowsStack.setHuggingPriority(.defaultLow, for: .horizontal)

    for (index, row) in rows.enumerated() {
      rowsStack.addArrangedSubview(row)
      row.setContentHuggingPriority(.defaultLow, for: .horizontal)
      // Stretch each row to the stack width (`.leading` alone does not).
      row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
      if index < rows.count - 1 {
        let divider = Self.divider()
        rowsStack.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
      }
    }

    addSubview(headerLabel)
    addSubview(card)
    card.addSubview(rowsStack)

    NSLayoutConstraint.activate([
      headerLabel.topAnchor.constraint(equalTo: topAnchor),
      headerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      headerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

      card.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 6),
      card.leadingAnchor.constraint(equalTo: leadingAnchor),
      card.trailingAnchor.constraint(equalTo: trailingAnchor),
      card.bottomAnchor.constraint(equalTo: bottomAnchor),

      rowsStack.topAnchor.constraint(equalTo: card.topAnchor),
      rowsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      rowsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
      rowsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private static func divider() -> NSView {
    let line = NSView()
    line.wantsLayer = true
    line.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.border)
    line.translatesAutoresizingMaskIntoConstraints = false
    line.heightAnchor.constraint(equalToConstant: 1).isActive = true

    let wrap = NSView()
    wrap.translatesAutoresizingMaskIntoConstraints = false
    wrap.setContentHuggingPriority(.defaultLow, for: .horizontal)
    wrap.addSubview(line)
    NSLayoutConstraint.activate([
      line.topAnchor.constraint(equalTo: wrap.topAnchor),
      line.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
      line.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 48),
      line.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
      wrap.heightAnchor.constraint(equalToConstant: 1),
    ])
    return wrap
  }
}

// MARK: - Row

/// Full-width settings row: leading icon + title (+ optional subtitle), trailing chevron.
final class SettingsRowView: NSView {
  private let hitButton = NSButton(title: "", target: nil, action: nil)

  init(
    title: String,
    subtitle: String? = nil,
    symbol: String,
    target: AnyObject?,
    action: Selector,
    showsChevron: Bool = true
  ) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    setContentHuggingPriority(.defaultLow, for: .horizontal)
    setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    icon.contentTintColor = HomeTheme.accent
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
    icon.translatesAutoresizingMaskIntoConstraints = false
    icon.setContentHuggingPriority(.required, for: .horizontal)
    icon.setContentCompressionResistancePriority(.required, for: .horizontal)

    let titleLabel = HomeTheme.label(title, style: .body, weight: .medium)
    titleLabel.lineBreakMode = .byTruncatingTail
    // Titles must stay visible — never compress to an icon-only strip.
    titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

    let textStack = NSStackView()
    textStack.orientation = .vertical
    textStack.alignment = .leading
    textStack.spacing = 1
    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
    textStack.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    textStack.setHuggingPriority(.defaultLow, for: .horizontal)
    textStack.addArrangedSubview(titleLabel)

    if let subtitle, !subtitle.isEmpty {
      let sub = HomeTheme.label(subtitle, style: .caption1)
      sub.textColor = HomeTheme.secondaryText
      sub.lineBreakMode = .byTruncatingTail
      sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      sub.setContentHuggingPriority(.defaultLow, for: .horizontal)
      textStack.addArrangedSubview(sub)
    }

    let chevron = NSImageView()
    chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
    chevron.contentTintColor = HomeTheme.tertiaryText
    chevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
    chevron.translatesAutoresizingMaskIntoConstraints = false
    chevron.isHidden = !showsChevron
    chevron.setContentHuggingPriority(.required, for: .horizontal)
    chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

    hitButton.target = target
    hitButton.action = action
    hitButton.bezelStyle = .regularSquare
    hitButton.isBordered = false
    hitButton.focusRingType = .exterior
    hitButton.setButtonType(.momentaryChange)
    hitButton.title = ""
    hitButton.toolTip = title
    hitButton.setAccessibilityLabel(title)
    if let subtitle, !subtitle.isEmpty {
      hitButton.setAccessibilityHelp(subtitle)
    }
    hitButton.setAccessibilityRole(.button)
    hitButton.translatesAutoresizingMaskIntoConstraints = false

    let row = NSStackView(views: [icon, textStack, chevron])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.distribution = .fill
    row.spacing = 12
    row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
    row.translatesAutoresizingMaskIntoConstraints = false
    row.setContentHuggingPriority(.defaultLow, for: .horizontal)
    row.setHuggingPriority(.defaultLow, for: .horizontal)

    addSubview(row)
    addSubview(hitButton)

    // HIG: interactive rows ≥ 44pt.
    let rowHeight: CGFloat = subtitle == nil ? HomeTheme.minHitTarget : 52
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: rowHeight),
      widthAnchor.constraint(greaterThanOrEqualToConstant: 200),

      icon.widthAnchor.constraint(equalToConstant: 22),
      icon.heightAnchor.constraint(equalToConstant: 22),
      chevron.widthAnchor.constraint(equalToConstant: 10),
      chevron.heightAnchor.constraint(equalToConstant: 14),

      row.topAnchor.constraint(equalTo: topAnchor),
      row.leadingAnchor.constraint(equalTo: leadingAnchor),
      row.trailingAnchor.constraint(equalTo: trailingAnchor),
      row.bottomAnchor.constraint(equalTo: bottomAnchor),

      hitButton.topAnchor.constraint(equalTo: topAnchor),
      hitButton.leadingAnchor.constraint(equalTo: leadingAnchor),
      hitButton.trailingAnchor.constraint(equalTo: trailingAnchor),
      hitButton.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
