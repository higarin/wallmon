import AppKit
import WallmonCore

/// A display as far as window placement is concerned.
public struct DisplayDescriptor: Equatable {
    public var id: CGDirectDisplayID
    /// Frame in global screen coordinates, in points.
    public var frame: NSRect
    public var scale: CGFloat

    public init(id: CGDirectDisplayID, frame: NSRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        self.scale = scale
    }

    /// The window frame for this display, its edges snapped to device pixels.
    public var snappedFrame: NSRect {
        func p(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        let minX = p(frame.minX), minY = p(frame.minY)
        return NSRect(x: minX, y: minY, width: p(frame.maxX) - minX, height: p(frame.maxY) - minY)
    }

    /// Every connected display; mirrored sets appear once.
    @MainActor
    public static func current() -> [DisplayDescriptor] {
        NSScreen.screens.compactMap { screen in
            guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return DisplayDescriptor(id: n.uint32Value, frame: screen.frame, scale: screen.backingScaleFactor)
        }
    }
}

/// What has to change to go from the current windows to one window per display.
public struct DisplayPlan: Equatable {
    public var add: [DisplayDescriptor] = []
    public var remove: [CGDirectDisplayID] = []
    public var update: [DisplayDescriptor] = []

    public var isEmpty: Bool { add.isEmpty && remove.isEmpty && update.isEmpty }

    public static func make(current: [CGDirectDisplayID: DisplayDescriptor], desired: [DisplayDescriptor]) -> DisplayPlan {
        var plan = DisplayPlan()
        let desiredIDs = Set(desired.map(\.id))
        plan.remove = current.keys.filter { !desiredIDs.contains($0) }.sorted()
        for d in desired {
            if let existing = current[d.id] {
                if existing != d { plan.update.append(d) }
            } else {
                plan.add.append(d)
            }
        }
        return plan
    }
}

/// Coalesces bursts of calls into one run after a quiet period, on the main queue.
@MainActor
public final class Debouncer {
    private let delay: DispatchTimeInterval
    private var pending: DispatchWorkItem?

    public init(delay: DispatchTimeInterval) {
        self.delay = delay
    }

    public func schedule(_ action: @escaping @MainActor () -> Void) {
        pending?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { action() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func cancel() {
        pending?.cancel()
        pending = nil
    }
}

/// Keeps exactly one desktop window on every display, following display configuration changes.
///
/// Having no display at all is a normal state: windows are created when displays appear.
@MainActor
public final class DisplayManager {
    public static let reconcileDelay = DispatchTimeInterval.milliseconds(250)

    private let displays: @MainActor () -> [DisplayDescriptor]
    private var config: Config
    private var windows: [CGDirectDisplayID: (descriptor: DisplayDescriptor, window: DisplayWindow)] = [:]
    private var latest: Snapshot?
    private let debouncer = Debouncer(delay: DisplayManager.reconcileDelay)
    private var observers: [NSObjectProtocol] = []
    /// Number of reconciliations performed, for tests and logs.
    public private(set) var reconcileCount = 0

    public init(config: Config, displays: @escaping @MainActor () -> [DisplayDescriptor] = DisplayDescriptor.current) {
        self.config = config
        self.displays = displays
    }

    public var displayIDs: [CGDirectDisplayID] { windows.keys.sorted() }

    func window(for id: CGDirectDisplayID) -> DisplayWindow? { windows[id]?.window }

    /// Creates the initial windows and starts following display, Space and wake events.
    public func start() {
        reconcile(reason: "launch")
        let app = NotificationCenter.default
        observers.append(app.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                         queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        })
        let ws = NSWorkspace.shared.notificationCenter
        for (name, reason) in [(NSWorkspace.activeSpaceDidChangeNotification, "space change"),
                               (NSWorkspace.didWakeNotification, "wake")] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.bringToFront(reason: reason) }
            })
        }
    }

    /// Debounces a burst of configuration-change notifications into one reconciliation.
    public func displaysChanged() {
        debouncer.schedule { [weak self] in self?.reconcile(reason: "screen parameters changed") }
    }

    /// Hands a new snapshot to every window; hidden ones skip it.
    public func show(_ snapshot: Snapshot) {
        latest = snapshot
        for entry in windows.values { entry.window.show(snapshot) }
    }

    public func apply(config new: Config) {
        config = new
        for entry in windows.values { entry.window.apply(config: new) }
    }

    /// Makes the window set match the displays, then re-fronts every window above the wallpaper.
    public func reconcile(reason: String) {
        reconcileCount += 1
        let desired = displays()
        let plan = DisplayPlan.make(current: windows.mapValues(\.descriptor), desired: desired)
        for id in plan.remove {
            windows.removeValue(forKey: id)?.window.close()
        }
        for d in plan.update {
            guard let w = windows[d.id]?.window else { continue }
            w.window.setFrame(d.snappedFrame, display: false)
            // The content view follows the frame; the scale is pushed explicitly so contentsScale never lags.
            w.view.dashboard.setSize(d.snappedFrame.size, scale: d.scale)
            windows[d.id] = (d, w)
        }
        for d in plan.add {
            let w = DisplayWindow(frame: d.snappedFrame, scale: d.scale, config: config)
            w.onBecameVisible = { [weak self] w in self?.showLatest(on: w) }
            windows[d.id] = (d, w)
            // Skipped while still occluded; the visibility change then delivers it.
            if let latest { w.show(latest) }
        }
        bringToFront(reason: reason, log: false)
        let summary = desired.map { d in
            "\(d.id):\(NSStringFromRect(d.snappedFrame))@\(d.scale)x"
        }.joined(separator: " ")
        let windowSummary = windows.values.map { e in
            "\(e.descriptor.id)->#\(e.window.window.windowNumber) level=\(e.window.window.level.rawValue) frame=\(NSStringFromRect(e.window.window.frame)) scale=\(e.window.view.dashboard.scale)"
        }.sorted().joined(separator: "; ")
        Log.window.notice("""
            reconcile (\(reason, privacy: .public)): displays=\(desired.count, privacy: .public) [\(summary, privacy: .public)] \
            added=\(plan.add.map(\.id), privacy: .public) removed=\(plan.remove, privacy: .public) \
            updated=\(plan.update.map(\.id), privacy: .public) windows=[\(windowSummary, privacy: .public)]
            """)
    }

    /// Keeps the windows in front of the system wallpaper window at the same level.
    public func bringToFront(reason: String, log: Bool = true) {
        for entry in windows.values { entry.window.window.orderFrontRegardless() }
        if log {
            Log.window.notice("re-front (\(reason, privacy: .public)): windows=\(self.windows.count, privacy: .public)")
        }
    }

    private func showLatest(on w: DisplayWindow) {
        guard let latest else { return }
        w.show(latest)
        Log.render.notice("""
            became visible: window=\(w.window.windowNumber, privacy: .public) applied latest snapshot \
            age=\(String(format: "%.2f", -latest.timestamp.timeIntervalSinceNow), privacy: .public)s
            """)
    }
}
