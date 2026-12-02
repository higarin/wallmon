import AppKit
import Foundation
import WallmonCore
import WallmonUI

func printUsage() {
    FileHandle.standardError.write(Data("""
        usage: wallmon                     run the desktop dashboard
               wallmon --print-stats       print every sample to stdout
               wallmon --render-png <path> [--size WxH] [--scale N]
                                           render the dashboard with fixed sample values to a PNG
               wallmon --write-fallback-wallpaper
                                           write the title-only wallpaper and set it on every display

        """.utf8))
}

func percentText(_ v: Double?) -> String {
    v.map { String(format: "%5.1f%%", $0) } ?? "    -"
}

/// Debug output: prints every snapshot the sampler publishes until interrupted.
func printStats() -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    let config = Config.load()
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "HH:mm:ss"
    let sampler = Sampler(interval: config.interval) { s in
        let diskText = s.disk.map { String(format: "%5.1f%% free %.0f GB", $0.usedPercent, $0.freeGB) } ?? "-"
        let loadText = s.load.map { String(format: "%.2f %.2f %.2f", $0.one, $0.five, $0.fifteen) } ?? "-"
        print("\(fmt.string(from: s.timestamp))  \(s.computerName)"
              + "  cpu \(percentText(s.cpuPercent))  mem \(percentText(s.memoryPercent))"
              + "  disk \(diskText)  load \(loadText)"
              + "  lan \(s.lanIP?.description ?? "-")  tailscale \(s.tailscaleIP?.description ?? "-")"
              + "  history cpu \(s.cpuHistory.count)/\(s.historyCapacity) mem \(s.memoryHistory.count)/\(s.historyCapacity)")
    }
    sampler.start()
    withExtendedLifetime(sampler) { dispatchMain() }
}

/// Runs the resident dashboard: desktop-level windows, no Dock icon, no menu bar.
@MainActor
func runApp() -> Never {
    let lock = acquireInstanceLock()
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controller = AppController(config: Config.load())
    app.delegate = controller
    withExtendedLifetime((controller, lock)) { app.run() }
    exit(0)
}

/// Takes the single-instance lock, exiting with status 0 (so launchd's KeepAlive does not respawn)
/// when another copy already runs. An unusable lock file only disables the guard.
func acquireInstanceLock() -> InstanceLock? {
    do {
        let lock = try InstanceLock()
        Log.app.notice("instance lock acquired: \(lock.path, privacy: .public)")
        return lock
    } catch InstanceLock.Failure.held {
        Log.app.notice("another wallmon instance holds the lock; exiting")
        FileHandle.standardError.write(Data("wallmon: another instance is already running; exiting\n".utf8))
        exit(0)
    } catch {
        Log.app.error("instance lock unavailable, running unguarded: \(String(describing: error), privacy: .public)")
        FileHandle.standardError.write(Data("wallmon: instance lock unavailable (\(error)); running unguarded\n".utf8))
        return nil
    }
}

/// Renders the fixed sample snapshot offscreen, by default at the 1728 x 1117 pt @2x reference size.
@MainActor
func renderPNG(_ options: ArraySlice<String>) -> Never {
    var opts = options
    guard let path = opts.popFirst() else { printUsage(); exit(64) }
    var size = CGSize(width: 1728, height: 1117)
    var scale: CGFloat = 2
    while let flag = opts.popFirst() {
        guard let value = opts.popFirst() else { printUsage(); exit(64) }
        switch flag {
        case "--size":
            let parts = value.split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { printUsage(); exit(64) }
            size = CGSize(width: parts[0], height: parts[1])
        case "--scale":
            guard let s = Double(value), s > 0 else { printUsage(); exit(64) }
            scale = s
        default:
            printUsage(); exit(64)
        }
    }
    do {
        let image = try OffscreenRenderer.image(config: Config.load(), snapshot: .sample(), size: size, scale: scale)
        try OffscreenRenderer.writePNG(image, to: URL(fileURLWithPath: path))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("render failed: \(error)\n".utf8))
        exit(1)
    }
}

/// Writes the title-only fallback wallpaper for every display and sets it as the desktop picture.
@MainActor
func writeFallbackWallpaper() -> Never {
    // NSScreen needs the shared application to be initialized; it is never run.
    NSApplication.shared.setActivationPolicy(.prohibited)
    do {
        let set = try FallbackWallpaper.install(config: Config.load())
        if set.isEmpty {
            FileHandle.standardError.write(Data("no displays; nothing set\n".utf8))
        }
        for (screen, url) in set {
            print("\(screen.localizedName): \(url.path)")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("fallback wallpaper failed: \(error)\n".utf8))
        exit(1)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case nil:
    MainActor.assumeIsolated { runApp() }
case "--print-stats":
    printStats()
case "--render-png":
    MainActor.assumeIsolated { renderPNG(args.dropFirst()) }
case "--write-fallback-wallpaper" where args.count == 1:
    MainActor.assumeIsolated { writeFallbackWallpaper() }
default:
    printUsage()
    exit(64)
}
