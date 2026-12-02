import AppKit
import Foundation
import WallmonCore
import WallmonUI

func printUsage() {
    FileHandle.standardError.write(Data("usage: wallmon [--print-stats]\n".utf8))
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
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controller = AppController(config: Config.load())
    app.delegate = controller
    withExtendedLifetime(controller) { app.run() }
    exit(0)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case nil:
    MainActor.assumeIsolated { runApp() }
case "--print-stats":
    printStats()
default:
    printUsage()
    exit(64)
}
