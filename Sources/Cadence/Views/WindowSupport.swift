import SwiftUI
import AppKit

extension View {
    /// Sets `\.visualsActive` to false while this view's window is fully hidden
    /// (minimised, covered, on another Space), so animations can pause.
    func tracksWindowVisibility() -> some View {
        modifier(WindowVisibilityModifier())
    }

    /// Keeps this view's window above other apps' windows, on every Space.
    func floatingWindow() -> some View {
        background(WindowConfigurator { window in
            window.level = .floating
            window.collectionBehavior.insert(.canJoinAllSpaces)
            window.isMovableByWindowBackground = true
        })
    }
}

private struct WindowVisibilityModifier: ViewModifier {
    @State private var visible = true

    func body(content: Content) -> some View {
        content
            .environment(\.visualsActive, visible)
            .background(WindowVisibilityObserver { isVisible in
                if visible != isVisible { visible = isVisible }
            })
    }
}

/// Reports the hosting window's occlusion state.
private struct WindowVisibilityObserver: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onChange = onChange
    }

    final class ObserverView: NSView {
        var onChange: ((Bool) -> Void)?
        private var token: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard let window else { return }
            token = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                self?.report()
            }
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        private func report() {
            guard let window else { return }
            onChange?(window.occlusionState.contains(.visible))
        }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }
    }
}

/// Runs `configure` on the hosting NSWindow once it exists.
private struct WindowConfigurator: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> ConfiguringView {
        let view = ConfiguringView()
        view.configure = configure
        return view
    }

    func updateNSView(_ view: ConfiguringView, context: Context) {}

    final class ConfiguringView: NSView {
        var configure: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self] in self?.configure?(window) }
        }
    }
}
