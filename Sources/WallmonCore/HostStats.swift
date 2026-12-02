import Darwin
import Foundation
import SystemConfiguration

/// Cumulative CPU ticks summed over all cores, as reported by the kernel.
public struct CPUTicks: Equatable, Sendable {
    public var user: UInt64
    public var system: UInt64
    public var idle: UInt64
    public var nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    public var total: UInt64 { user + system + idle + nice }
}

/// Turns successive cumulative tick readings into a CPU usage percentage.
public struct CPUUsageCalculator: Sendable {
    private var baseline: CPUTicks?

    public init() {}

    /// Records the reading as the new baseline and returns the usage since the previous one.
    /// There is no value for the first reading, after `reset()`, when any counter went
    /// backwards, or when no ticks elapsed.
    public mutating func update(_ ticks: CPUTicks) -> Double? {
        defer { baseline = ticks }
        guard let prev = baseline else { return nil }
        guard ticks.user >= prev.user, ticks.system >= prev.system,
              ticks.idle >= prev.idle, ticks.nice >= prev.nice else { return nil }
        let dTotal = ticks.total - prev.total
        guard dTotal > 0 else { return nil }
        let dIdle = ticks.idle - prev.idle
        return (1 - Double(dIdle) / Double(dTotal)) * 100
    }

    /// Forgets the baseline so the next reading only records a new one (e.g. after sleep).
    public mutating func reset() {
        baseline = nil
    }
}

/// Root volume usage.
public struct DiskUsage: Equatable, Sendable {
    /// Used share of the volume, 0-100, counting space reserved from ordinary users as used.
    public var usedPercent: Double
    /// Space available to ordinary users, in bytes.
    public var freeBytes: UInt64

    public init(usedPercent: Double, freeBytes: UInt64) {
        self.usedPercent = usedPercent
        self.freeBytes = freeBytes
    }

    /// Free space in decimal gigabytes (10^9 bytes), matching Finder and v0.
    public var freeGB: Double { Double(freeBytes) / 1_000_000_000 }

    public init?(blocks: UInt64, availableBlocks: UInt64, blockSize: UInt64) {
        guard blocks > 0 else { return nil }
        let used = (1 - Double(availableBlocks) / Double(blocks)) * 100
        self.init(usedPercent: min(100, max(0, used)), freeBytes: availableBlocks * blockSize)
    }
}

/// 1, 5 and 15 minute load averages.
public struct LoadAverage: Equatable, Sendable {
    public var one: Double
    public var five: Double
    public var fifteen: Double

    public init(one: Double, five: Double, fifteen: Double) {
        self.one = one
        self.five = five
        self.fifteen = fifteen
    }
}

/// Share of physical memory in use (active + wired + compressed pages), 0-100.
public func memoryUsedPercent(activePages: UInt64, wiredPages: UInt64, compressorPages: UInt64,
                              pageSize: UInt64, physicalMemory: UInt64) -> Double? {
    guard physicalMemory > 0 else { return nil }
    let used = Double(activePages + wiredPages + compressorPages) * Double(pageSize)
    return min(100, max(0, used / Double(physicalMemory) * 100))
}

/// Reads host-wide statistics through in-process kernel APIs (no subprocesses).
public final class HostStats {
    private let host: mach_port_t
    private let pageSize: UInt64
    private let physicalMemory: UInt64

    public init() {
        // mach_host_self() returns a new send right on every call, so take it once.
        host = mach_host_self()
        pageSize = UInt64(vm_kernel_page_size)
        physicalMemory = ProcessInfo.processInfo.physicalMemory
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    /// Cumulative CPU ticks of all cores, or `nil` if the kernel call fails.
    public func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return CPUTicks(user: UInt64(t.0), system: UInt64(t.1), idle: UInt64(t.2), nice: UInt64(t.3))
    }

    /// Memory in use as a percentage of physical memory, or `nil` if the kernel call fails.
    public func memoryPercent() -> Double? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return memoryUsedPercent(activePages: UInt64(info.active_count),
                                 wiredPages: UInt64(info.wire_count),
                                 compressorPages: UInt64(info.compressor_page_count),
                                 pageSize: pageSize, physicalMemory: physicalMemory)
    }

    /// Usage of the root volume, or `nil` if `statfs` fails.
    public func rootDisk() -> DiskUsage? {
        var fs = statfs()
        guard statfs("/", &fs) == 0 else { return nil }
        return DiskUsage(blocks: fs.f_blocks, availableBlocks: fs.f_bavail, blockSize: UInt64(fs.f_bsize))
    }

    /// System load averages, or `nil` if they are unavailable.
    public func loadAverage() -> LoadAverage? {
        var loads = [Double](repeating: 0, count: 3)
        guard getloadavg(&loads, 3) == 3 else { return nil }
        return LoadAverage(one: loads[0], five: loads[1], fifteen: loads[2])
    }

    /// The user-visible computer name (System Settings > General > Sharing).
    public static func computerName() -> String {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String?, !name.isEmpty {
            return name
        }
        var buf = [CChar](repeating: 0, count: 256)
        if gethostname(&buf, buf.count) == 0 {
            let name = String(cString: buf)
            if !name.isEmpty { return name }
        }
        return "Mac"
    }
}
