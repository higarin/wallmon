import AppKit
import WallmonCore

/// A layer-hosting view that shows the dashboard layer tree; it never draws itself.
@MainActor
public final class DashboardView: NSView {
    public let dashboard: DashboardLayers

    /// The dashboard layout is computed in a top-left-origin space. For a layer-hosting view,
    /// AppKit derives the backing layer's flipped geometry from this property, so the view
    /// itself must be flipped for the hosted layer tree to render in that space. The view
    /// draws nothing and handles no events.
    public override var isFlipped: Bool { true }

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
