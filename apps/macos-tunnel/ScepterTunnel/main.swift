import AppKit
import Foundation

// Programmatic AppKit entry. Do NOT use `@main` on NSApplicationDelegate:
// that only calls NSApplicationMain and never installs the delegate when there
// is no Main storyboard/nib (Dock icon, zero windows).
//
// Also: relying solely on applicationDidFinishLaunching is fragile when the
// binary is launched directly / under the Xcode debug stub — bootstrap UI here.
fputs("[Time2VPN] main.swift entry\n", stderr)
fflush(stderr)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
_ = app.setActivationPolicy(.regular)

delegate.startUIIfNeeded()
fputs("[Time2VPN] UI bootstrapped from main; windows=\(NSApp.windows.count)\n", stderr)
fflush(stderr)

app.run()
