import AppKit
import WallmonCore

/// Owns the desktop windows and keeps them on screen for the lifetime of the app.
@MainActor
public final class AppController: NSObject, NSApplicationDelegate {
    private var config: Config
    private var windows: [DesktopWindow] = []

    public init(config: Config) {
        self.config = config
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let screens = NSScreen.screens
        Log.app.notice("launch: pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public) screens=\(screens.count, privacy: .public)")
        guard let screen = NSScreen.main ?? screens.first else {
            Log.window.notice("no display; running without windows")
            return
        }
        let window = DesktopWindow(frame: screen.frame, background: NSColor(config.background))
        let view = DashboardView(frame: NSRect(origin: .zero, size: screen.frame.size),
                                 scale: screen.backingScaleFactor, config: config)
        window.contentView = view
        view.dashboard.apply(snapshot: .sample())
        window.orderFrontRegardless()
        windows.append(window)
        Log.window.notice("""
            window created: number=\(window.windowNumber, privacy: .public) \
            level=\(window.level.rawValue, privacy: .public) \
            frame=\(NSStringFromRect(window.frame), privacy: .public) \
            screenFrame=\(NSStringFromRect(screen.frame), privacy: .public) \
            backingScale=\(window.backingScaleFactor, privacy: .public) \
            screenCount=\(screens.count, privacy: .public) \
            visible=\(window.isVisible, privacy: .public)
            """)
    }
}

extension NSColor {
    /// The config color as an sRGB `NSColor`.
    public convenience init(_ c: WallmonCore.RGBColor, alpha: CGFloat = 1) {
        self.init(srgbRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: alpha)
    }
}
