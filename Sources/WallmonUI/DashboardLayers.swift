import AppKit
import QuartzCore
import WallmonCore

/// The dashboard's Core Animation layer tree for one display.
///
/// Geometry is recomputed only when the size, scale, config or the set of title/address lines
/// changes; a new snapshot otherwise just swaps the strings that changed and the chart paths.
@MainActor
public final class DashboardLayers {
    public let root = CALayer()
    let title = CATextLayer()
    let rule = CALayer()
    let tailscale = CATextLayer()
    let lan = CATextLayer()
    let cpuLabel = CATextLayer()
    let cpuValue = CATextLayer()
    let cpuChart = ChartLayer()
    let memoryLabel = CATextLayer()
    let memoryValue = CATextLayer()
    let memoryChart = ChartLayer()
    let diskLabel = CATextLayer()
    let diskValue = CATextLayer()
    let diskTrack = CALayer()
    let diskFill = CALayer()
    let load = CATextLayer()
    let timestampIcon = LastUpdatedIconLayer()
    let timestamp = CATextLayer()

    public private(set) var size: CGSize
    public private(set) var scale: CGFloat
    public private(set) var config: Config
    public private(set) var snapshot: Snapshot?
    /// `false` draws only the background, title and accent rule.
    public let showsStats: Bool
    private var text: DashboardText?
    private var layout: DashboardLayout?

    public init(size: CGSize, scale: CGFloat, config: Config, showsStats: Bool = true) {
        self.size = size
        self.scale = scale
        self.config = config
        self.showsStats = showsStats
        // Top-left origin, matching how the layout stacks rows from the top. This flag alone
        // does not decide the rendered orientation: in the live window AppKit derives the
        // hosted root's flipped geometry from DashboardView.isFlipped, and the offscreen
        // renderer flips its bitmap context instead (see OffscreenRenderer).
        root.isGeometryFlipped = true
        root.frame = CGRect(origin: .zero, size: size)
        for t in textLayers {
            t.truncationMode = .end
            t.isWrapped = false
            root.addSublayer(t)
        }
        for l in [rule, cpuChart, memoryChart, diskTrack, timestampIcon] as [CALayer] { root.addSublayer(l) }
        diskTrack.addSublayer(diskFill)
        cpuLabel.string = DashboardText.cpuLabel
        memoryLabel.string = DashboardText.memoryLabel
        diskLabel.string = DashboardText.diskLabel
        // Stats layers still get laid out, so the title and rule land exactly where the live view puts them.
        for l in statsLayers { l.isHidden = !showsStats }
        withoutAnimation {
            applyColors()
            applyScale()
        }
    }

    private var textLayers: [CATextLayer] {
        [title, tailscale, lan, cpuLabel, cpuValue, memoryLabel, memoryValue, diskLabel, diskValue, load, timestamp]
    }

    /// Everything except the background, title and accent rule.
    var statsLayers: [CALayer] {
        [tailscale, lan, cpuLabel, cpuValue, cpuChart, memoryLabel, memoryValue, memoryChart,
         diskLabel, diskValue, diskTrack, load, timestampIcon, timestamp]
    }

    private var allLayers: [CALayer] {
        textLayers + [root, rule, cpuChart, cpuChart.grid, cpuChart.area, cpuChart.line, cpuChart.dot,
                      memoryChart, memoryChart.grid, memoryChart.area, memoryChart.line, memoryChart.dot,
                      diskTrack, diskFill, timestampIcon, timestampIcon.outline, timestampIcon.arrowhead]
    }

    /// Resizes the tree for a display of `size` points at `scale` pixels per point.
    public func setSize(_ size: CGSize, scale: CGFloat) {
        guard size != self.size || scale != self.scale else { return }
        let scaleChanged = scale != self.scale
        self.size = size
        self.scale = scale
        withoutAnimation {
            root.frame = CGRect(origin: .zero, size: size)
            if scaleChanged { applyScale() }
            relayout()
        }
    }

    /// Applies new settings: colors are swapped in place, label, visibility and position changes relayout.
    public func apply(config new: Config) {
        guard new != config else { return }
        let colorsChanged = new.background != config.background || new.foreground != config.foreground
            || new.accent != config.accent
        let positionChanged = new.position != config.position
        config = new
        withoutAnimation {
            if colorsChanged { applyColors() }
            // update() relayouts only when the text lines change, so a corner change alone must force it.
            if positionChanged { layout = nil }
            if let snapshot { update(DashboardText(snapshot: snapshot, config: config), snapshot: snapshot) }
        }
    }

    /// Shows a new snapshot.
    public func apply(snapshot new: Snapshot) {
        snapshot = new
        withoutAnimation {
            update(DashboardText(snapshot: new, config: config), snapshot: new)
        }
    }

    // MARK: - Private

    private func update(_ new: DashboardText, snapshot: Snapshot) {
        let old = text
        text = new
        if layout == nil || old?.title != new.title || old?.tailscaleLine != new.tailscaleLine
            || old?.lanLine != new.lanLine {
            relayout()
            return
        }
        guard let layout else { return }
        setText(cpuValue, new.cpuValue, layout.fonts.rowValue, layout.cpuValue, layout)
        setText(memoryValue, new.memoryValue, layout.fonts.rowValue, layout.memoryValue, layout)
        setText(diskValue, new.diskValue, layout.fonts.rowValue, layout.diskValue, layout)
        setText(load, new.loadLine, layout.fonts.load, layout.load, layout)
        setText(timestamp, new.timestamp, layout.fonts.timestamp, layout.timestamp, layout)
        applyDiskFill(new.diskFraction, layout)
        cpuChart.setSeries(snapshot.cpuHistory, capacity: snapshot.historyCapacity)
        memoryChart.setSeries(snapshot.memoryHistory, capacity: snapshot.historyCapacity)
    }

    /// Recomputes every frame from the current size, scale and text.
    private func relayout() {
        guard let text, let snapshot else { return }
        let l = DashboardLayout(size: size, scale: scale, text: text, position: config.position)
        layout = l
        let f = l.fonts
        setText(title, text.title, f.title, l.title, l, force: true)
        rule.frame = l.snap(l.rule)
        rule.cornerRadius = rule.frame.height / 2
        setOptionalText(tailscale, text.tailscaleLine, f.address, l.tailscale, l)
        setOptionalText(lan, text.lanLine, f.address, l.lan, l)
        setText(cpuLabel, DashboardText.cpuLabel, f.rowLabel, l.cpuLabel, l, force: true)
        setText(cpuValue, text.cpuValue, f.rowValue, l.cpuValue, l, force: true)
        setText(memoryLabel, DashboardText.memoryLabel, f.rowLabel, l.memoryLabel, l, force: true)
        setText(memoryValue, text.memoryValue, f.rowValue, l.memoryValue, l, force: true)
        setText(diskLabel, DashboardText.diskLabel, f.rowLabel, l.diskLabel, l, force: true)
        setText(diskValue, text.diskValue, f.rowValue, l.diskValue, l, force: true)
        setText(load, text.loadLine, f.load, l.load, l, force: true)
        timestampIcon.setGeometry(frame: l.snap(l.timestampIcon))
        setText(timestamp, text.timestamp, f.timestamp, l.timestamp, l, force: true)
        cpuChart.setGeometry(frame: l.snap(l.cpuChart), u: l.u, scale: scale)
        memoryChart.setGeometry(frame: l.snap(l.memoryChart), u: l.u, scale: scale)
        cpuChart.setSeries(snapshot.cpuHistory, capacity: snapshot.historyCapacity)
        memoryChart.setSeries(snapshot.memoryHistory, capacity: snapshot.historyCapacity)
        diskTrack.frame = l.snap(l.diskTrack)
        diskTrack.cornerRadius = diskTrack.frame.height / 2
        diskFill.cornerRadius = diskTrack.frame.height / 2
        applyDiskFill(text.diskFraction, l)
        Log.render.notice("""
            relayout: size=\(NSStringFromSize(self.size), privacy: .public) scale=\(self.scale, privacy: .public) \
            u=\(l.u, privacy: .public) title=\(NSStringFromRect(self.title.frame), privacy: .public) \
            cpuChart=\(NSStringFromRect(self.cpuChart.frame), privacy: .public) \
            addressLines=\(text.tailscaleLine != nil ? 1 : 0, privacy: .public)+\(text.lanLine != nil ? 1 : 0, privacy: .public)
            """)
    }

    /// Swaps the string only when it changed, so unchanged text is never re-rasterized.
    private func setText(_ layer: CATextLayer, _ s: String, _ font: NSFont, _ slot: TextSlot,
                         _ l: DashboardLayout, force: Bool = false) {
        guard force || (layer.string as? String) != s else { return }
        if (layer.string as? String) != s { layer.string = s }
        if (layer.font as? NSFont) != font {
            layer.font = font
            layer.fontSize = font.pointSize
        }
        layer.alignmentMode = slot.alignment == .left ? .left : .right
        layer.frame = l.textFrame(s, font: font, slot: slot)
    }

    private func setOptionalText(_ layer: CATextLayer, _ s: String?, _ font: NSFont, _ slot: TextSlot?,
                                 _ l: DashboardLayout) {
        guard let s, let slot else {
            layer.isHidden = true
            return
        }
        layer.isHidden = !showsStats
        setText(layer, s, font, slot, l, force: true)
    }

    private func applyDiskFill(_ fraction: Double?, _ l: DashboardLayout) {
        let track = diskTrack.bounds
        guard let fraction else {
            diskFill.isHidden = true
            return
        }
        diskFill.isHidden = false
        // Never narrower than a circle, so 0% still shows a dot.
        let w = min(max(track.height, track.width * CGFloat(fraction)), track.width)
        diskFill.frame = l.snap(CGRect(x: 0, y: 0, width: w, height: track.height))
    }

    private func applyColors() {
        let fg = CGColor.srgb(config.foreground)
        let accent = CGColor.srgb(config.accent)
        root.backgroundColor = CGColor.srgb(config.background)
        title.foregroundColor = fg
        rule.backgroundColor = accent
        for t in [tailscale, lan] { t.foregroundColor = fg.copy(alpha: 0.92) }
        for t in [cpuLabel, cpuValue, memoryLabel, memoryValue, diskLabel, diskValue] { t.foregroundColor = fg }
        load.foregroundColor = fg.copy(alpha: 0.85)
        // The icon is drawn in the same color as the time it labels.
        let timestampColor = fg.copy(alpha: 0.8) ?? fg
        timestamp.foregroundColor = timestampColor
        timestampIcon.setColor(timestampColor)
        cpuChart.setColors(foreground: fg, accent: accent)
        memoryChart.setColors(foreground: fg, accent: accent)
        diskTrack.backgroundColor = fg.copy(alpha: 0.20)
        diskFill.backgroundColor = accent
    }

    private func applyScale() {
        for l in allLayers { l.contentsScale = scale }
    }

    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

extension CGColor {
    /// The config color in the sRGB color space.
    static func srgb(_ c: WallmonCore.RGBColor) -> CGColor {
        CGColor(srgbRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: 1)
    }
}
