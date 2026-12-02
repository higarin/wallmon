import Dispatch
import Foundation
import Network

/// An immutable view of everything the dashboard shows at one sampling instant.
public struct Snapshot: Sendable {
    /// When the fast sample was taken.
    public let timestamp: Date
    /// CPU usage 0-100; `nil` right after launch or wake, or when the kernel call failed.
    public let cpuPercent: Double?
    public let memoryPercent: Double?
    public let load: LoadAverage?
    public let disk: DiskUsage?
    public let computerName: String
    public let lanIP: IPAddress?
    public let tailscaleIP: IPAddress?
    /// Valid CPU samples, oldest first, at most `historyCapacity` long.
    public let cpuHistory: [Double]
    /// Valid memory samples, oldest first, at most `historyCapacity` long.
    public let memoryHistory: [Double]
    public let historyCapacity: Int
    /// Sampling interval in seconds in effect when the sample was taken.
    public let interval: Int

    public init(timestamp: Date, cpuPercent: Double?, memoryPercent: Double?, load: LoadAverage?,
                disk: DiskUsage?, computerName: String, lanIP: IPAddress?, tailscaleIP: IPAddress?,
                cpuHistory: [Double], memoryHistory: [Double], historyCapacity: Int, interval: Int) {
        self.timestamp = timestamp
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.load = load
        self.disk = disk
        self.computerName = computerName
        self.lanIP = lanIP
        self.tailscaleIP = tailscaleIP
        self.cpuHistory = cpuHistory
        self.memoryHistory = memoryHistory
        self.historyCapacity = historyCapacity
        self.interval = interval
    }
}

/// Tells whether the machine was suspended between two readings by comparing a clock that keeps
/// counting during sleep with one that stops.
public struct SuspendDetector: Sendable {
    /// Minimum sleep time that counts as a suspension.
    public static let threshold: Double = 1.0

    private let nanosPerTick: Double
    private var previous: (continuous: UInt64, absolute: UInt64)?

    public init(timebase: mach_timebase_info_data_t = SuspendDetector.systemTimebase) {
        nanosPerTick = Double(timebase.numer) / Double(timebase.denom)
    }

    public static var systemTimebase: mach_timebase_info_data_t {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }

    /// Records a reading of both clocks (in mach ticks) and returns whether the machine slept for at
    /// least `threshold` seconds since the previous reading. The first reading never counts.
    public mutating func update(continuous: UInt64, absolute: UInt64) -> Bool {
        defer { previous = (continuous, absolute) }
        guard let previous, continuous >= previous.continuous, absolute >= previous.absolute else { return false }
        let continuousDelta = continuous - previous.continuous
        let absoluteDelta = absolute - previous.absolute
        // The absolute clock stops while asleep, so the continuous clock gets ahead by the sleep time.
        guard continuousDelta > absoluteDelta else { return false }
        return Double(continuousDelta - absoluteDelta) * nanosPerTick / 1e9 >= Self.threshold
    }
}

/// Periodically samples host statistics and publishes a `Snapshot` after every fast sample.
///
/// All mutable state lives on a private serial queue; only immutable snapshots leave it.
public final class Sampler: @unchecked Sendable {
    public static let historyCapacity = 300
    public static let slowInterval = 30
    static let slowLeeway = DispatchTimeInterval.seconds(3)
    static let networkDebounce = DispatchTimeInterval.seconds(1)

    private let queue = DispatchQueue(label: "com.higarin.wallmon.sampler", qos: .utility,
                                      autoreleaseFrequency: .workItem)
    private let handlerQueue: DispatchQueue
    private let handler: (Snapshot) -> Void
    private let slowHook: (@Sendable () -> Void)?

    // Everything below is confined to `queue`.
    private let stats = HostStats()
    private var interval: Int
    private var cpu = CPUUsageCalculator()
    private var suspend = SuspendDetector()
    private var cpuHistory = RingBuffer<Double>(capacity: Sampler.historyCapacity)
    private var memoryHistory = RingBuffer<Double>(capacity: Sampler.historyCapacity)
    private var disk: DiskUsage?
    private var computerName = "Mac"
    private var addresses = NetworkAddresses(lan: nil, tailscale: nil)
    private var fastTimer: DispatchSourceTimer?
    private var slowTimer: DispatchSourceTimer?
    private var pathMonitor: NWPathMonitor?
    private var pendingNetworkRefresh: DispatchWorkItem?

    /// - Parameters:
    ///   - interval: Seconds between fast samples.
    ///   - handlerQueue: Queue on which `handler` receives each snapshot.
    ///   - slowHook: Extra work run on the sampler queue with every slow sample (every 30 s).
    public init(interval: Int, handlerQueue: DispatchQueue = .main, slowHook: (@Sendable () -> Void)? = nil,
                handler: @escaping (Snapshot) -> Void) {
        self.interval = max(1, interval)
        self.handlerQueue = handlerQueue
        self.slowHook = slowHook
        self.handler = handler
    }

    /// Starts sampling; the first snapshot is published immediately.
    public func start() {
        queue.async { [self] in
            guard fastTimer == nil else { return }
            // Slow values first so the very first snapshot already has disk, name and IPs.
            sampleSlow()

            let slow = DispatchSource.makeTimerSource(queue: queue)
            slow.schedule(deadline: .now() + .seconds(Self.slowInterval),
                          repeating: .seconds(Self.slowInterval), leeway: Self.slowLeeway)
            slow.setEventHandler { [weak self] in self?.sampleSlow() }
            slow.resume()
            slowTimer = slow

            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] _ in self?.scheduleNetworkRefresh() }
            monitor.start(queue: queue)
            pathMonitor = monitor

            startFastTimer(firstDeadline: .now())
        }
    }

    /// Stops all timers and network monitoring. History is kept.
    public func stop() {
        queue.async { [self] in
            fastTimer?.cancel()
            fastTimer = nil
            slowTimer?.cancel()
            slowTimer = nil
            pathMonitor?.cancel()
            pathMonitor = nil
            pendingNetworkRefresh?.cancel()
            pendingNetworkRefresh = nil
        }
    }

    /// Changes the fast sampling interval, keeping the history.
    public func setInterval(_ seconds: Int) {
        queue.async { [self] in
            let newValue = max(1, seconds)
            guard newValue != interval else { return }
            interval = newValue
            // Keep the cadence: the next sample comes one new interval from now, not immediately.
            if fastTimer != nil { startFastTimer(firstDeadline: .now() + .seconds(newValue)) }
        }
    }

    /// Discards the CPU baseline so a delta spanning system sleep never enters the history.
    public func resetCPUBaseline() {
        queue.async { [self] in cpu.reset() }
    }

    // MARK: - Sampling (on `queue`)

    private func startFastTimer(firstDeadline: DispatchTime) {
        fastTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // Leeway of 10% lets the system coalesce wakeups with other timers.
        timer.schedule(deadline: firstDeadline, repeating: .seconds(interval),
                       leeway: .milliseconds(interval * 100))
        timer.setEventHandler { [weak self] in self?.sampleFast() }
        timer.resume()
        fastTimer = timer
    }

    private func sampleFast() {
        let now = Date()
        // A suspension since the previous sample would make the CPU delta span the sleep; start over.
        if suspend.update(continuous: mach_continuous_time(), absolute: mach_absolute_time()) { cpu.reset() }
        let cpuPct = stats.cpuTicks().flatMap { cpu.update($0) }
        let memPct = stats.memoryPercent()
        // Each chart only records its own valid samples.
        if let cpuPct { cpuHistory.append(cpuPct) }
        if let memPct { memoryHistory.append(memPct) }
        let snapshot = Snapshot(timestamp: now, cpuPercent: cpuPct, memoryPercent: memPct,
                                load: stats.loadAverage(), disk: disk, computerName: computerName,
                                lanIP: addresses.lan, tailscaleIP: addresses.tailscale,
                                cpuHistory: cpuHistory.elements, memoryHistory: memoryHistory.elements,
                                historyCapacity: Self.historyCapacity, interval: interval)
        let handler = self.handler
        handlerQueue.async { handler(snapshot) }
    }

    private func sampleSlow() {
        disk = stats.rootDisk()
        computerName = HostStats.computerName()
        addresses = NetworkAddresses.current()
        slowHook?()
    }

    private func scheduleNetworkRefresh() {
        pendingNetworkRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.addresses = NetworkAddresses.current()
        }
        pendingNetworkRefresh = work
        queue.asyncAfter(deadline: .now() + Self.networkDebounce, execute: work)
    }
}
