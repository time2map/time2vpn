import AppKit

/// Preferences pane: default route profile + data paths (embedded in main window).
/// HIG: settings apply immediately — no Save/Cancel pair.
final class PreferencesViewController: NSViewController {
  private let store = ProfileStore.shared
  private var routePopup: NSPopUpButton!
  private var pathLabel: NSTextField!
  private var onChanged: (() -> Void)?

  init(onChanged: (() -> Void)? = nil, onClose: (() -> Void)? = nil) {
    self.onChanged = onChanged
    // onClose unused — main window Back chrome dismisses the detail.
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    view = buildContent()
    reload()
  }

  private func buildContent() -> NSView {
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = HomeTheme.cgColor(HomeTheme.windowBackground)

    routePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    routePopup.target = self
    routePopup.action = #selector(routeChanged)
    routePopup.setAccessibilityLabel("Default route")

    pathLabel = NSTextField(wrappingLabelWithString: "")
    pathLabel.font = .monospacedSystemFont(ofSize: HomeTheme.TextStyle.caption1.font.pointSize, weight: .regular)
    pathLabel.textColor = HomeTheme.secondaryText
    pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let stack = NSStackView(views: [
      labeled("Default route", routePopup),
      hintLabel("Used when a proxy profile’s Routing is “Default”. Per-profile bindings override this on Start."),
      labeled("Database", pathLabel),
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: HomeTheme.margin),
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HomeTheme.margin),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HomeTheme.margin),
      pathLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
      routePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
    ])
    return root
  }

  private func reload() {
    routePopup.removeAllItems()
    for r in store.routeProfiles {
      routePopup.addItem(withTitle: r.name)
      routePopup.lastItem?.tag = r.id
    }
    if let item = routePopup.itemArray.first(where: { $0.tag == store.selectedRouteID }) {
      routePopup.select(item)
    }
    pathLabel.stringValue = AppPaths.databasePath()
  }

  @objc private func routeChanged() {
    let id = routePopup.selectedItem?.tag ?? store.selectedRouteID
    store.selectRoute(id)
    onChanged?()
  }

  private func labeled(_ title: String, _ control: NSView) -> NSView {
    let label = HomeTheme.label(title, style: .callout, weight: .medium)
    label.widthAnchor.constraint(equalToConstant: 110).isActive = true
    let row = NSStackView(views: [label, control])
    row.orientation = .horizontal
    row.alignment = .top
    row.spacing = 10
    return row
  }

  private func hintLabel(_ text: String) -> NSTextField {
    let f = NSTextField(wrappingLabelWithString: text)
    f.font = HomeTheme.TextStyle.caption1.font
    f.textColor = HomeTheme.secondaryText
    f.preferredMaxLayoutWidth = 460
    return f
  }
}
