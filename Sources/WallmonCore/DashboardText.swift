import CoreGraphics
import Foundation

/// The strings and bar value the dashboard shows for one snapshot under one config.
public struct DashboardText: Equatable, Sendable {
    public static let cpuLabel = "CPU"
    public static let memoryLabel = "MEMORY"
    public static let diskLabel = "DISK"

    public var title: String
    /// `nil` when the line is turned off or there is no address.
    public var tailscaleLine: String?
    public var lanLine: String?
    public var cpuValue: String
    public var memoryValue: String
    public var diskValue: String
    /// Used fraction of the root volume, 0-1; `nil` when unknown.
    public var diskFraction: Double?
    public var loadLine: String
    /// The sample time as HH:MM:SS; the dashboard marks it as the last update with an icon.
    public var timestamp: String

    public init(snapshot s: Snapshot, config: Config, calendar: Calendar = .current) {
        title = config.label ?? s.computerName
        tailscaleLine = config.showTailscaleIP ? s.tailscaleIP.map { "Tailscale   \($0)" } : nil
        lanLine = config.showLANIP ? s.lanIP.map { "LAN   \($0)" } : nil
        cpuValue = Self.percent(s.cpuPercent)
        memoryValue = Self.percent(s.memoryPercent)
        if let d = s.disk {
            diskValue = String(format: "%.0f%%", d.usedPercent) + String(format: "  ·  Free %.0f GB", d.freeGB)
            diskFraction = max(0, min(1, d.usedPercent / 100))
        } else {
            diskValue = "-"
            diskFraction = nil
        }
        loadLine = s.load.map { String(format: "Load Average   %.2f   %.2f   %.2f", $0.one, $0.five, $0.fifteen) }
            ?? "Load Average   -"
        let t = calendar.dateComponents([.hour, .minute, .second], from: s.timestamp)
        timestamp = String(format: "%02d:%02d:%02d", t.hour ?? 0, t.minute ?? 0, t.second ?? 0)
    }

    /// A failed measurement is shown as "-".
    static func percent(_ v: Double?) -> String {
        v.map { String(format: "%.0f%%", $0) } ?? "-"
    }
}

/// Geometry of a history chart on a fixed 0-100% vertical scale.
public enum ChartGeometry {
    /// Plot points for `series` in a `width` x `height` box, with y measured up from the bottom.
    ///
    /// Samples are right-aligned in a `capacity`-wide window: the newest value is always at the
    /// right edge and the line grows in from the left as samples accumulate.
    public static func points(series: [Double], capacity: Int, width: CGFloat, height: CGFloat) -> [CGPoint] {
        let values = series.suffix(capacity)
        let n = values.count
        let span = CGFloat(max(1, capacity - 1))
        return values.enumerated().map { i, v in
            let slot = (capacity - n) + i
            return CGPoint(x: width * CGFloat(slot) / span,
                           y: height * CGFloat(max(0, min(100, v))) / 100)
        }
    }
}

extension Snapshot {
    /// Fixed, deterministic values for previews and offscreen rendering.
    public static func sample(historyCapacity: Int = 300) -> Snapshot {
        let count = historyCapacity * 2 / 3
        let cpu = (0..<count).map { i in
            let x = Double(i)
            return max(0, min(100, 30 + 20 * sin(x / 9) + 10 * sin(x / 2.7)))
        }
        let mem = (0..<count).map { i in 55 + 5 * sin(Double(i) / 40) }
        var c = DateComponents()
        c.year = 2026; c.month = 1; c.day = 2; c.hour = 12; c.minute = 34; c.second = 56
        let timestamp = Calendar.current.date(from: c) ?? Date(timeIntervalSince1970: 0)
        return Snapshot(timestamp: timestamp, cpuPercent: cpu.last, memoryPercent: mem.last,
                        load: LoadAverage(one: 1.23, five: 2.34, fifteen: 3.45),
                        disk: DiskUsage(usedPercent: 47.4, freeBytes: 512_300_000_000),
                        computerName: "wallmon-sample",
                        lanIP: IPAddress("192.168.1.23"), tailscaleIP: IPAddress("100.101.102.103"),
                        cpuHistory: cpu, memoryHistory: mem,
                        historyCapacity: historyCapacity, interval: 2)
    }
}
