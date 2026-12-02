import AppKit
import WallmonCore

/// The static system wallpaper shown whenever the dashboard windows are not: before launch,
/// during crash recovery and on the lock screen. It carries only the background, title and
/// accent rule, drawn at the same positions as the live dashboard.
@MainActor
public enum FallbackWallpaper {
    public struct Display: Equatable {
        public var size: CGSize
        public var scale: CGFloat
        public var isMain: Bool

        public init(size: CGSize, scale: CGFloat, isMain: Bool) {
            self.size = size
            self.scale = scale
            self.isMain = isMain
        }

        var pixelSize: (width: Int, height: Int) {
            (Int((size.width * scale).rounded()), Int((size.height * scale).rounded()))
        }
    }

    public nonisolated static var defaultDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/wallmon", isDirectory: true)
    }

    /// The image file for a display. Keyed by background color so a color change gets a new path
    /// (the system reloads it); displays whose pixel size differs from the main display's get the
    /// size appended, so each display gets an exact-fit image while reruns reuse the same files.
    public static func fileURL(background: WallmonCore.RGBColor, display: Display, main: Display?, directory: URL) -> URL {
        var name = "fallback-\(background.hexString)"
        if let main, !display.isMain, display.pixelSize != main.pixelSize {
            name += "-\(display.pixelSize.width)x\(display.pixelSize.height)"
        }
        return directory.appendingPathComponent(name + ".png")
    }

    /// Snapshot carrying only what the fallback shows: the computer name for the default title.
    static func snapshot(computerName: String) -> Snapshot {
        Snapshot(timestamp: Date(), cpuPercent: nil, memoryPercent: nil, load: nil, disk: nil,
                 computerName: computerName, lanIP: nil, tailscaleIP: nil,
                 cpuHistory: [], memoryHistory: [], historyCapacity: 1, interval: 1)
    }

    /// Renders the wallpaper for one display and writes it to `url`, replacing any previous file.
    public static func write(config: Config, display: Display, computerName: String, to url: URL) throws {
        let image = try OffscreenRenderer.image(config: config, snapshot: snapshot(computerName: computerName),
                                                size: display.size, scale: display.scale, showsStats: false)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try OffscreenRenderer.writePNG(image, to: url)
    }

    /// Writes an image per connected display and sets it as that display's desktop picture
    /// (current Space only). Returns the screen-to-file assignments.
    @discardableResult
    public static func install(config: Config, directory: URL = defaultDirectory) throws -> [(NSScreen, URL)] {
        let screens = NSScreen.screens
        let main = screens.first
        let mainDisplay = main.map { Display(size: $0.frame.size, scale: $0.backingScaleFactor, isMain: true) }
        let name = HostStats.computerName()
        var result: [(NSScreen, URL)] = []
        for screen in screens {
            let display = Display(size: screen.frame.size, scale: screen.backingScaleFactor, isMain: screen == main)
            let url = fileURL(background: config.background, display: display, main: mainDisplay, directory: directory)
            try write(config: config, display: display, computerName: name, to: url)
            // Fill the screen; the image is already the display's exact pixel size.
            let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                .allowClipping: true,
                .fillColor: NSColor(config.background),
            ]
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            Log.app.notice("""
                fallback wallpaper set: \(url.path, privacy: .public) \
                size=\(NSStringFromSize(display.size), privacy: .public) scale=\(display.scale, privacy: .public)
                """)
            result.append((screen, url))
        }
        return result
    }
}
