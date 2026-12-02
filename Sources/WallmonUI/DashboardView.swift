import AppKit
import WallmonCore

/// A layer-hosting view that shows the dashboard layer tree; it never draws itself.
@MainActor
public final class DashboardView: NSView {
    public let dashboard: DashboardLayers

    public init(frame: NSRect, scale: CGFloat, config: Config) {
        dashboard = DashboardLayers(size: frame.size, scale: scale, config: config)
        super.init(frame: frame)
        // Assigning the layer before wantsLayer makes this a layer-hosting view.
        layer = dashboard.root
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        dashboard.setSize(newSize, scale: window?.backingScaleFactor ?? dashboard.scale)
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let window else { return }
        dashboard.setSize(bounds.size, scale: window.backingScaleFactor)
        Log.render.notice("backing properties changed: scale=\(window.backingScaleFactor, privacy: .public)")
    }
}
