import AppKit
import WallmonCore

/// Owns the sampler and the desktop windows for the lifetime of the app.
@MainActor
public final class AppController: NSObject, NSApplicationDelegate {
    private var config: Config
    private var windows: [DisplayWindow] = []
    private var sampler: Sampler?
    private var latest: Snapshot?
    private var activity: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []

    public init(config: Config) {
        self.config = config
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("launch: pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public) interval=\(self.config.interval, privacy: .public)")
        // App Nap would stretch the sampling timers while every window is hidden, distorting the history's time axis.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Continuous host statistics sampling")
        Log.app.notice("app nap disabled: activity options=userInitiatedAllowingIdleSystemSleep")
        createWindows()
        observeWorkspace()

        let sampler = Sampler(interval: config.interval) { [weak self] snapshot in
            MainActor.assumeIsolated { self?.receive(snapshot) }
        }
        self.sampler = sampler
        sampler.start()
    }

    private func createWindows() {
        let screens = NSScreen.screens
        guard let screen = NSScreen.main ?? screens.first else {
            Log.window.notice("no display; running without windows")
            return
        }
        let w = DisplayWindow(frame: screen.frame, scale: screen.backingScaleFactor, config: config)
        w.onBecameVisible = { [weak self] w in self?.showLatest(on: w) }
        w.window.orderFrontRegardless()
        windows.append(w)
        Log.window.notice("""
            window created: number=\(w.window.windowNumber, privacy: .public) \
            level=\(w.window.level.rawValue, privacy: .public) \
            frame=\(NSStringFromRect(w.window.frame), privacy: .public) \
            backingScale=\(w.window.backingScaleFactor, privacy: .public) \
            screenCount=\(screens.count, privacy: .public) \
            visible=\(w.isVisible, privacy: .public)
            """)
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        })
    }

    private func receive(_ snapshot: Snapshot) {
        latest = snapshot
        for w in windows { w.show(snapshot) }
    }

    private func showLatest(on w: DisplayWindow) {
        guard let latest else { return }
        w.show(latest)
        Log.render.notice("""
            became visible: window=\(w.window.windowNumber, privacy: .public) applied latest snapshot \
            age=\(String(format: "%.2f", -latest.timestamp.timeIntervalSinceNow), privacy: .public)s
            """)
    }

    private func didWake() {
        // A CPU delta spanning the sleep would put a bogus value into the history.
        sampler?.resetCPUBaseline()
        Log.app.notice("did wake: CPU baseline reset")
    }
}

extension NSColor {
    /// The config color as an sRGB `NSColor`.
    public convenience init(_ c: WallmonCore.RGBColor, alpha: CGFloat = 1) {
        self.init(srgbRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: alpha)
    }
}
