import AppKit
import SwiftUI

/// Centers the traffic lights in Jack's 38-point top strips and keeps them there through
/// resizes and full screen, since the hidden title bar would otherwise leave them higher.
struct WindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> ChromeView { ChromeView() }
    func updateNSView(_ view: ChromeView, context: Context) { view.apply() }

    final class ChromeView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.apply() }
                }
            }
            apply()
        }

        func apply() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let container = close.superview?.superview else { return }
            let height = JackMetrics.stripHeight
            var frame = container.frame
            if frame.height != height || frame.origin.y != window.frame.height - height {
                frame.size.height = height
                frame.origin.y = window.frame.height - height
                container.frame = frame
            }
            for (index, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(type) else { continue }
                let origin = NSPoint(x: 14 + CGFloat(index) * 20, y: ((height - button.frame.height) / 2).rounded())
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

/// Ice's window: a standard unified toolbar with the conversation's title, where macOS places
/// the traffic lights and draws the toolbar's Liquid Glass itself.
struct IceWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> ChromeView { ChromeView() }
    func updateNSView(_ view: ChromeView, context: Context) {}

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titleVisibility = .visible
            window.titlebarAppearsTransparent = false
            window.toolbarStyle = .unified
            // Basic moved the traffic lights into its own strip; let AppKit lay them out again.
            DispatchQueue.main.async {
                window.standardWindowButton(.closeButton)?.superview?.superview?.needsLayout = true
                window.contentView?.superview?.needsLayout = true
            }
        }
    }
}

/// Drops a window's content while it is closed. macOS keeps the Settings window alive, and on macOS 27 SwiftUI
/// keeps one observation per redraw of a grouped form, so a hidden Settings window grew with every agent event.
struct ReleasedWhenClosed<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var open = true
    @State private var size = CGSize.zero

    var body: some View {
        Group {
            if open {
                content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            } else {
                // The same size, so the window does not move or jump when it comes back.
                Color.clear.frame(width: size.width, height: size.height)
            }
        }
        .background(WindowOpenState(open: $open))
    }
}

private struct WindowOpenState: NSViewRepresentable {
    @Binding var open: Bool
    func makeNSView(context: Context) -> StateView { StateView() }
    func updateNSView(_ view: StateView, context: Context) { view.changed = { open = $0 } }

    final class StateView: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            observers = [(NSWindow.willCloseNotification, false), (NSWindow.didBecomeKeyNotification, true)].map { name, value in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.changed(value) }
                }
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}
