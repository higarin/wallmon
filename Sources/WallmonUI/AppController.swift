import AppKit
import WallmonCore

/// Owns the sampler and the display windows for the lifetime of the app.
@MainActor
public final class AppController: NSObject, NSApplicationDelegate {
    private var config: Config
    private let displays: DisplayManager
    private var sampler: Sampler?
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

        let sampler = Sampler(interval: config.interval) { [weak self] snapshot in
            MainActor.assumeIsolated { self?.receive(snapshot) }
        }
        self.sampler = sampler
        sampler.start()
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        })
    }

    private func receive(_ snapshot: Snapshot) {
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
