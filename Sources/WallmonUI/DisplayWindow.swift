import AppKit
import WallmonCore

/// One display's desktop window and dashboard, updated only while some part of it is visible.
@MainActor
final class DisplayWindow {
    let window: DesktopWindow
    let view: DashboardView
    /// Called when the window turns visible, so the owner can hand over the latest snapshot.
    var onBecameVisible: ((DisplayWindow) -> Void)?
    private(set) var isVisible: Bool
    // Counters since the last occlusion change, logged as evidence that hidden windows skip work.
    private var applied = 0
    private var skipped = 0
    private var observer: NSObjectProtocol?

    init(frame: NSRect, scale: CGFloat, config: Config) {
        window = DesktopWindow(frame: frame, background: NSColor(config.background))
        view = DashboardView(frame: NSRect(origin: .zero, size: frame.size), scale: scale, config: config)
        window.contentView = view
        isVisible = window.occlusionState.contains(.visible)
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.occlusionChanged() }
        }
    }

    func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        window.orderOut(nil)
        window.close()
    }

    /// Shows the snapshot now if the window is visible; otherwise it is picked up on becoming visible.
    func show(_ snapshot: Snapshot) {
        guard isVisible else {
            skipped += 1
            return
        }
        applied += 1
        view.dashboard.apply(snapshot: snapshot)
    }

    func apply(config: Config) {
        window.backgroundColor = NSColor(config.background)
        view.dashboard.apply(config: config)
    }

    private func occlusionChanged() {
        let visible = window.occlusionState.contains(.visible)
        guard visible != isVisible else { return }
        Log.window.notice("""
            occlusion: window=\(self.window.windowNumber, privacy: .public) \
            visible=\(visible, privacy: .public) \
            appliedWhileVisible=\(self.applied, privacy: .public) skippedWhileHidden=\(self.skipped, privacy: .public)
            """)
        isVisible = visible
        applied = 0
        skipped = 0
        if visible { onBecameVisible?(self) }
    }
}
