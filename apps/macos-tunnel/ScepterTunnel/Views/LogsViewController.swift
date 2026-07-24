import AppKit

/// Full-pane logs: monospaced selectable text filling the detail host, with Copy.
final class LogsViewController: NSViewController {
  private(set) var logView: NSTextView!
  private var statsLabel: NSTextField!
  private var onClose: (() -> Void)?

  init(onClose: (() -> Void)? = nil) {
    self.onClose = onClose
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    view = buildContent()
  }

  func appendLine(_ attributed: NSAttributedString) {
    logView.textStorage?.append(attributed)
    logView.scrollToEndOfDocument(nil)
  }

  func clear() {
    logView.string = ""
  }

  func updateStats(_ text: String) {
    statsLabel.stringValue = text
  }

  private func buildContent() -> NSView {
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.windowBackground)

    statsLabel = NSTextField(labelWithString: "↑ 0 B/s   ↓ 0 B/s")
    statsLabel.font = .monospacedDigitSystemFont(ofSize: HomeTheme.TextStyle.caption1.font.pointSize, weight: .regular)
    statsLabel.textColor = HomeTheme.tertiaryText
    statsLabel.translatesAutoresizingMaskIntoConstraints = false
    statsLabel.setAccessibilityLabel("Transfer rates")

    let copyButton = NSButton(title: "Copy", target: self, action: #selector(copyLogs))
    copyButton.bezelStyle = .rounded
    copyButton.font = HomeTheme.TextStyle.callout.font(weight: .semibold)
    copyButton.focusRingType = .exterior
    copyButton.translatesAutoresizingMaskIntoConstraints = false
    copyButton.setAccessibilityLabel("Copy logs")

    let clearButton = NSButton(title: "Clear", target: self, action: #selector(clearLogs))
    clearButton.bezelStyle = .rounded
    clearButton.font = HomeTheme.TextStyle.callout.font(weight: .medium)
    clearButton.focusRingType = .exterior
    clearButton.translatesAutoresizingMaskIntoConstraints = false
    clearButton.setAccessibilityLabel("Clear logs")

    let toolbar = NSStackView(views: [statsLabel, NSView(), clearButton, copyButton])
    toolbar.orientation = .horizontal
    toolbar.alignment = .centerY
    toolbar.spacing = 8
    toolbar.translatesAutoresizingMaskIntoConstraints = false

    logView = NSTextView(frame: .zero)
    logView.isEditable = false
    logView.isSelectable = true
    logView.isRichText = false
    logView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    logView.textColor = HomeTheme.logText
    logView.backgroundColor = HomeTheme.logBackground
    logView.drawsBackground = true
    logView.minSize = NSSize(width: 0, height: 0)
    logView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    logView.isVerticallyResizable = true
    logView.isHorizontallyResizable = false
    // Autoresizing (not Auto Layout) — avoids the classic narrow documentView strip.
    logView.autoresizingMask = [.width]
    logView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    logView.textContainer?.widthTracksTextView = true
    logView.textContainerInset = NSSize(width: 10, height: 10)
    logView.setAccessibilityLabel("Log messages")

    let scroll = NSScrollView()
    scroll.documentView = logView
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.drawsBackground = false
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 10
    scroll.layer?.backgroundColor = HomeTheme.logBackground.cgColor
    scroll.translatesAutoresizingMaskIntoConstraints = false

    root.addSubview(toolbar)
    root.addSubview(scroll)
    NSLayoutConstraint.activate([
      toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
      toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      toolbar.heightAnchor.constraint(equalToConstant: 28),

      scroll.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 10),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -HomeTheme.marginCompact),
    ])
    return root
  }

  @objc private func copyLogs() {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(logView.string, forType: .string)
  }

  @objc private func clearLogs() {
    clear()
  }
}
