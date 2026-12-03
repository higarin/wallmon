import AppKit
import WallmonCore

/// Owns the sampler and the display windows for the lifetime of the app.
@MainActor
public final class AppController: NSObject, NSApplicationDelegate {
    private var config: Config
    private let displays: DisplayManager
    private var sampler: Sampler?
    private var configWatcher: ConfigWatcher?
    private var lastInterval: Int?
    private var activity: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []

    public init(config: Config) {
        self.config = config
        displays = DisplayManager(config: config)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("launch: pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public) interval=\(self.config.interval, privacy: .public)")
        // App Nap would stretch the sampling timers while every window is hidden, distorting the history's time axis.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Continuous host statistics sampling")
        Log.app.notice("app nap disabled: activity options=userInitiatedAllowingIdleSystemSleep")
        displays.start()
        observeWorkspace()

        let watcher = ConfigWatcher(initial: config) { [weak self] new in
            MainActor.assumeIsolated { self?.apply(config: new) }
        }
        configWatcher = watcher
        watcher.start()

        // The slow sample doubles as the fallback config check, catching changes the watches missed.
        let sampler = Sampler(interval: config.interval, slowHook: { [weak watcher] in
            DispatchQueue.main.async { watcher?.check() }
        }) { [weak self] snapshot in
            MainActor.assumeIsolated { self?.receive(snapshot) }
        }
        self.sampler = sampler
        sampler.start()
    }

    /// Applies edited settings: colors and layout to the windows, interval to the sampler (history is kept).
    private func apply(config new: Config) {
        let old = config
        config = new
        displays.apply(config: new)
        if new.interval != old.interval { sampler?.setInterval(new.interval) }
        Log.config.notice("""
            config reloaded: background=#\(new.background.hexString, privacy: .public) \
            foreground=#\(new.foreground.hexString, privacy: .public) accent=#\(new.accent.hexString, privacy: .public) \
            label=\(new.label ?? "(computer name)", privacy: .public) \
            showTailscaleIP=\(new.showTailscaleIP, privacy: .public) showLANIP=\(new.showLANIP, privacy: .public) \
            interval=\(new.interval, privacy: .public) position=\(new.position.rawValue, privacy: .public)
            """)
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        })
    }

    private func receive(_ snapshot: Snapshot) {
        if let last = lastInterval, last != snapshot.interval {
            Log.app.notice("""
                sampling interval \(last, privacy: .public)s -> \(snapshot.interval, privacy: .public)s; \
                history kept: cpu=\(snapshot.cpuHistory.count, privacy: .public) memory=\(snapshot.memoryHistory.count, privacy: .public)
                """)
        }
        lastInterval = snapshot.interval
        displays.show(snapshot)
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
