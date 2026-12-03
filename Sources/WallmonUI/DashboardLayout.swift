import AppKit
import WallmonCore

/// Where a single-line text item goes: its top edge, the edge it is aligned to, and how wide it may grow.
public struct TextSlot: Equatable {
    public enum Alignment: Equatable { case left, right }

    /// Left edge for `.left`, right edge for `.right`.
    public var anchorX: CGFloat
    public var top: CGFloat
    public var maxWidth: CGFloat
    public var alignment: Alignment
    /// Shift applied to the layer's top so its baseline lands where AppKit string drawing puts it.
    public var baselineShift: CGFloat = 0
}

/// The fonts of the dashboard, scaled by the layout unit.
public struct DashboardFonts {
    public let title, address, rowLabel, rowValue, load, timestamp: NSFont

    public init(u: CGFloat) {
        title = Self.helvetica(52 * u, bold: true)
        address = Self.helvetica(28 * u, bold: true)
        rowLabel = Self.helvetica(25 * u, bold: true)
        rowValue = Self.helvetica(32 * u, bold: true)
        load = Self.helvetica(20 * u, bold: false)
        timestamp = Self.helvetica(18 * u, bold: false)
    }

    static func helvetica(_ size: CGFloat, bold: Bool) -> NSFont {
        if bold {
            return NSFont(name: "Helvetica-Bold", size: size) ?? NSFont.boldSystemFont(ofSize: size)
        }
        return NSFont(name: "Helvetica", size: size) ?? NSFont.systemFont(ofSize: size)
    }
}

/// How far a `CATextLayer` must be raised (negative) to put its baseline where AppKit string drawing
/// puts it, per font role, in layout units. Measured by comparing glyph centroids of offscreen renders
/// against the original wallpaper renderer at 1x and 2x; the title and row labels already agree.
enum BaselineShift {
    static let address: CGFloat = -0.8
    static let rowValue: CGFloat = -0.65
    static let small: CGFloat = -0.3
}

/// Positions of every dashboard element in a top-left-origin coordinate space of the display's size.
///
/// The elements form one compact panel anchored to a screen corner; only a title wider than the
/// panel grows out of it toward the far side of the screen. Rows stack inside the panel in a
/// layout unit `u` relative to a 1728 x 1117 pt display, so smaller displays get the same
/// proportions and the panel stays at most about 450 pt tall on any display.
public struct DashboardLayout {
    public let size: CGSize
    public let scale: CGFloat
    public let u: CGFloat
    public let fonts: DashboardFonts
    public let position: PanelPosition
    /// The panel in screen coordinates. It holds every element except the part of a long title
    /// (and, in a right corner, its accent rule) that grows out of it.
    public let panelFrame: CGRect

    public let title: TextSlot
    public let rule: CGRect
    public let tailscale: TextSlot?
    public let lan: TextSlot?
    public let cpuLabel, cpuValue: TextSlot
    public let cpuChart: CGRect
    public let memoryLabel, memoryValue: TextSlot
    public let memoryChart: CGRect
    public let diskLabel, diskValue: TextSlot
    public let diskTrack: CGRect
    public let load: TextSlot
    public let timestamp: TextSlot

    /// Height of the CPU and memory charts, in layout units.
    static let chartHeight: CGFloat = 25

    /// The layout unit for a display: the tighter of its width and height relative to 1728 x 1117 pt,
    /// never above 1 so the panel stays the same size on larger displays.
    public static func unit(for size: CGSize) -> CGFloat {
        // The height term keeps 16:9 and ultrawide displays from overflowing.
        min(size.width / 1728, size.height / 1117, 1)
    }

    /// Lays out the dashboard for `text` in the given screen corner; only the title and address
    /// lines influence the geometry.
    public init(size: CGSize, scale: CGFloat, text: DashboardText, position: PanelPosition = .bottomLeft) {
        self.size = size
        self.scale = scale
        self.position = position
        let W = size.width, H = size.height
        let u = Self.unit(for: size)
        self.u = u
        let f = DashboardFonts(u: u)
        fonts = f
        let margin = 90 * u
        let fullWidth = W - 2 * margin
        let panelW = min(780 * u, fullWidth)

        // The title may use the whole width between the margins. In a right corner a title wider
        // than the panel ends at the panel's right edge and starts left of the panel instead.
        let titleSize = NSAttributedString(string: text.title, attributes: [.font: f.title]).size()
        let titleX: CGFloat
        switch position {
        case .topLeft, .bottomLeft: titleX = 0
        case .topRight, .bottomRight: titleX = min(0, panelW - min(ceil(titleSize.width), fullWidth))
        }

        // Rows are stacked in panel-local coordinates, then moved to the panel's origin.
        var y: CGFloat = 0
        let title = TextSlot(anchorX: titleX, top: y, maxWidth: fullWidth, alignment: .left)
        y += titleSize.height + 8 * u

        // The rule starts where the title starts.
        let rule = CGRect(x: titleX, y: y, width: 220 * u, height: 4 * u)
        y += 18 * u

        func addressLine(_ line: String?) -> TextSlot? {
            guard let line else { return nil }
            let slot = TextSlot(anchorX: 0, top: y, maxWidth: panelW, alignment: .left,
                                baselineShift: BaselineShift.address * u)
            y += Self.lineHeight(line, f.address) + 5 * u
            return slot
        }
        let tailscale = addressLine(text.tailscaleLine)
        let lan = addressLine(text.lanLine)

        y += 10 * u
        // Value text sits 6u above the label; its height sets where the chart or bar starts.
        let headerH = Self.lineHeight("0%", f.rowValue)
        func header() -> (TextSlot, TextSlot, CGFloat) {
            let label = TextSlot(anchorX: 0, top: y, maxWidth: panelW, alignment: .left)
            let value = TextSlot(anchorX: panelW, top: y - 6 * u, maxWidth: panelW, alignment: .right,
                                 baselineShift: BaselineShift.rowValue * u)
            return (label, value, y + headerH + 4 * u)
        }

        let chartH = Self.chartHeight * u
        let (cpuLabel, cpuValue, cpuTop) = header()
        let cpuChart = CGRect(x: 0, y: cpuTop, width: panelW, height: chartH)
        y = cpuTop + chartH + 10 * u

        let (memoryLabel, memoryValue, memoryTop) = header()
        let memoryChart = CGRect(x: 0, y: memoryTop, width: panelW, height: chartH)
        y = memoryTop + chartH + 10 * u

        let barH = 14 * u
        let (diskLabel, diskValue, diskTop) = header()
        let diskTrack = CGRect(x: 0, y: diskTop, width: panelW, height: barH)
        y = diskTop + barH + 10 * u

        let load = TextSlot(anchorX: 0, top: y + 2 * u, maxWidth: panelW, alignment: .left,
                            baselineShift: BaselineShift.small * u)
        y = load.top + Self.lineHeight("Load Average   0.00   0.00   0.00", f.load) + 4 * u

        // Right-aligned to the panel's right edge, below the load line.
        let tsH = Self.lineHeight("Last updated 00:00:00", f.timestamp)
        let timestamp = TextSlot(anchorX: panelW, top: y, maxWidth: panelW, alignment: .right,
                                 baselineShift: BaselineShift.small * u)
        let contentH = y + tsH

        let originX: CGFloat, originY: CGFloat
        switch position {
        case .topLeft, .bottomLeft: originX = margin
        case .topRight, .bottomRight: originX = W - margin - panelW
        }
        switch position {
        case .topLeft, .topRight: originY = 64 * u
        case .bottomLeft, .bottomRight: originY = H - 64 * u - contentH
        }
        panelFrame = CGRect(x: originX, y: originY, width: panelW, height: contentH)

        func move(_ s: TextSlot) -> TextSlot {
            var s = s
            s.anchorX += originX
            s.top += originY
            return s
        }
        func move(_ r: CGRect) -> CGRect { r.offsetBy(dx: originX, dy: originY) }
        self.title = move(title)
        self.rule = move(rule)
        self.tailscale = tailscale.map(move)
        self.lan = lan.map(move)
        self.cpuLabel = move(cpuLabel)
        self.cpuValue = move(cpuValue)
        self.cpuChart = move(cpuChart)
        self.memoryLabel = move(memoryLabel)
        self.memoryValue = move(memoryValue)
        self.memoryChart = move(memoryChart)
        self.diskLabel = move(diskLabel)
        self.diskValue = move(diskValue)
        self.diskTrack = move(diskTrack)
        self.load = move(load)
        self.timestamp = move(timestamp)
    }

    /// Height of one line of `s` as laid out by AppKit's string drawing.
    static func lineHeight(_ s: String, _ font: NSFont) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: font]).size().height
    }

    /// The frame of a text layer showing `s`, sized to the text and snapped to pixels.
    public func textFrame(_ s: String, font: NSFont, slot: TextSlot) -> CGRect {
        let measured = NSAttributedString(string: s, attributes: [.font: font]).size()
        let width = min(ceil(measured.width), slot.maxWidth)
        let x = slot.alignment == .left ? slot.anchorX : slot.anchorX - width
        let top = slot.top + slot.baselineShift
        return snap(CGRect(x: x, y: top, width: width, height: ceil(measured.height)))
    }

    /// Rounds a rect's edges to the nearest device pixel.
    public func snap(_ r: CGRect) -> CGRect {
        func p(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        let minX = p(r.minX), minY = p(r.minY)
        return CGRect(x: minX, y: minY, width: p(r.maxX) - minX, height: p(r.maxY) - minY)
    }
}
