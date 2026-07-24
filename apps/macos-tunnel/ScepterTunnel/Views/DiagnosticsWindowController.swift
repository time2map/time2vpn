import AppKit
import NetworkExtension

/// Diagnostics pane: VPN status, DNS, public IP, reachability probes (embedded in main window).
final class DiagnosticsViewController: NSViewController {
  private let store = ProfileStore.shared
  private var vpnStatus: NEVPNStatus
  private var onLog: ((String) -> Void)?

  private var textView: NSTextView!
  private var runButton: NSButton!
  private var copyButton: NSButton!
  private var statusLabel: NSTextField!
  private var lastSnapshot: DiagnosticsSnapshot?

  init(vpnStatus: NEVPNStatus, onLog: ((String) -> Void)? = nil, onClose: (() -> Void)? = nil) {
    self.vpnStatus = vpnStatus
    self.onLog = onLog
    // onClose unused — main window Back chrome dismisses the detail.
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    view = buildContent()
  }

  func updateVPNStatus(_ status: NEVPNStatus) {
    vpnStatus = status
    statusLabel?.stringValue = "VPN: \(DiagnosticsCollector.describe(status))"
    statusLabel?.setAccessibilityLabel("VPN status: \(DiagnosticsCollector.describe(status))")
  }

  private func buildContent() -> NSView {
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.windowBackground)

    statusLabel = HomeTheme.label(
      "VPN: \(DiagnosticsCollector.describe(vpnStatus))",
      style: .callout,
      weight: .medium
    )
    statusLabel.setAccessibilityLabel("VPN status")

    runButton = NSButton(title: "Run Diagnostics", target: self, action: #selector(runDiagnostics))
    runButton.bezelStyle = .rounded
    runButton.font = HomeTheme.TextStyle.body.font(weight: .semibold)
    runButton.focusRingType = .exterior
    runButton.setAccessibilityLabel("Run diagnostics")

    copyButton = NSButton(title: "Copy Report", target: self, action: #selector(copyReport))
    copyButton.bezelStyle = .rounded
    copyButton.font = HomeTheme.TextStyle.body.font(weight: .medium)
    copyButton.focusRingType = .exterior
    copyButton.isEnabled = false
    copyButton.setAccessibilityLabel("Copy diagnostics report")

    let buttons = NSStackView(views: [runButton, copyButton, NSView()])
    buttons.orientation = .horizontal
    buttons.spacing = 8

    textView = NSTextView()
    textView.isEditable = false
    textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    textView.textColor = HomeTheme.primaryText
    textView.backgroundColor = HomeTheme.logBackground
    textView.string = "Click “Run Diagnostics” to probe DNS, public IP, and reachability.\n"
    textView.setAccessibilityLabel("Diagnostics report")

    let scroll = NSScrollView()
    scroll.documentView = textView
    scroll.hasVerticalScroller = true
    scroll.borderType = .noBorder
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 10
    scroll.layer?.backgroundColor = HomeTheme.logBackground.cgColor

    for v in [statusLabel, buttons, scroll] as [NSView] {
      root.addSubview(v)
      v.translatesAutoresizingMaskIntoConstraints = false
    }

    NSLayoutConstraint.activate([
      statusLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: HomeTheme.marginCompact),
      statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),

      buttons.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 10),
      buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),

      scroll.topAnchor.constraint(equalTo: buttons.bottomAnchor, constant: 12),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.marginCompact),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.marginCompact),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -HomeTheme.marginCompact),
    ])

    return root
  }

  @objc private func runDiagnostics() {
    runButton.isEnabled = false
    textView.string = "Running diagnostics…\n"
    onLog?("Diagnostics started")
    let profileName = store.selectedProfile?.name
    Task {
      let snapshot = await DiagnosticsCollector.collect(
        vpnStatus: vpnStatus,
        selectedProfileName: profileName
      )
      await MainActor.run {
        self.lastSnapshot = snapshot
        self.textView.string = snapshot.plainText
        self.copyButton.isEnabled = true
        self.runButton.isEnabled = true
        self.onLog?("Diagnostics finished — public IP \(snapshot.publicIP)")
      }
    }
  }

  @objc private func copyReport() {
    guard let text = lastSnapshot?.plainText else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    onLog?("Diagnostics report copied to clipboard")
  }
}
