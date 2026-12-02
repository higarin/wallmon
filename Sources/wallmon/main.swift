import Foundation
import WallmonCore

func printUsage() {
    FileHandle.standardError.write(Data("usage: wallmon --print-stats\n".utf8))
}

func percentText(_ v: Double?) -> String {
    v.map { String(format: "%5.1f%%", $0) } ?? "    -"
}

/// Debug output: prints the current statistics once per second until interrupted.
func printStats() -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    let stats = HostStats()
    var cpu = CPUUsageCalculator()
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "HH:mm:ss"
    print("name: \(HostStats.computerName())")
    while true {
        let net = NetworkAddresses.current()
        let cpuPct = stats.cpuTicks().flatMap { cpu.update($0) }
        let disk = stats.rootDisk()
        let load = stats.loadAverage()
        let diskText = disk.map { String(format: "%5.1f%% free %.0f GB", $0.usedPercent, $0.freeGB) } ?? "-"
        let loadText = load.map { String(format: "%.2f %.2f %.2f", $0.one, $0.five, $0.fifteen) } ?? "-"
        print("\(fmt.string(from: Date()))  cpu \(percentText(cpuPct))  mem \(percentText(stats.memoryPercent()))"
              + "  disk \(diskText)  load \(loadText)"
              + "  lan \(net.lan?.description ?? "-")  tailscale \(net.tailscale?.description ?? "-")")
        sleep(1)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "--print-stats":
    printStats()
default:
    printUsage()
    exit(64)
}
