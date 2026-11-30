import AppKit
import SwiftUI

/// Invisible background view that makes the hosting window Studio Black: dark appearance, pure-black
/// window background and a transparent titlebar, so the Settings window's chrome matches the content
/// whatever the system appearance. Every step is guarded; outside a window it does nothing.
struct StudioWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        PrefsStudioWindowChromeView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? PrefsStudioWindowChromeView)?.applyChrome()
    }
}

private final class PrefsStudioWindowChromeView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyChrome()
    }

    func applyChrome() {
        guard let window else { return }
        if let dark = NSAppearance(named: .darkAqua), window.appearance?.name != dark.name {
            window.appearance = dark
        }
        if window.backgroundColor != DirectionCTheme.groundNSColor {
            window.backgroundColor = DirectionCTheme.groundNSColor
        }
        if !window.titlebarAppearsTransparent {
            window.titlebarAppearsTransparent = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
