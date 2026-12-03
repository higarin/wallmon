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

    /// The image file for a display. Keyed by everything that changes the image (background color,
    /// pixel size, title and panel corner) so any change gets a new path, which makes the system
    /// reload it, while reruns with the same content reuse the same file.
    public static func fileURL(background: WallmonCore.RGBColor, display: Display, title: String,
                               position: PanelPosition, directory: URL) -> URL {
        let name = "fallback-\(background.hexString)-\(display.pixelSize.width)x\(display.pixelSize.height)"
            + "-\(titleHash(title))-\(position.rawValue)"
        return directory.appendingPathComponent(name + ".png")
    }

    /// Short stable hash of the title: 32-bit FNV-1a over its UTF-8 bytes as 8 hex digits.
    nonisolated static func titleHash(_ title: String) -> String {
        var hash: UInt32 = 0x811C_9DC5
        for byte in title.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x0100_0193
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 8 - hex.count) + hex
    }

    /// Deletes every fallback image in `directory` except `keep`, so only the files currently set remain.
    nonisolated static func removeStale(in directory: URL, keeping keep: Set<String>) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix("fallback-") && name.hasSuffix(".png") && !keep.contains(name) {
            let url = directory.appendingPathComponent(name)
            do {
                try FileManager.default.removeItem(at: url)
                Log.app.notice("stale fallback wallpaper removed: \(url.path, privacy: .public)")
            } catch {
                Log.app.error("could not remove \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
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

    /// Writes an image per connected display, sets it as that display's desktop picture
    /// (current Space only) and then deletes older fallback images. Returns the screen-to-file assignments.
    @discardableResult
    public static func install(config: Config, directory: URL = defaultDirectory) throws -> [(NSScreen, URL)] {
        let screens = NSScreen.screens
        let main = screens.first
        let name = HostStats.computerName()
        let title = config.label ?? name
        var result: [(NSScreen, URL)] = []
        for screen in screens {
            let display = Display(size: screen.frame.size, scale: screen.backingScaleFactor, isMain: screen == main)
            let url = fileURL(background: config.background, display: display, title: title,
                              position: config.position, directory: directory)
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
        // Only after every display shows its new image, so no display is left pointing at a deleted file.
        removeStale(in: directory, keeping: Set(result.map { $0.1.lastPathComponent }))
        return result
    }
}
