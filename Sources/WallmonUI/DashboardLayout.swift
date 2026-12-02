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
        title = Self.helvetica(120 * u, bold: true)
        address = Self.helvetica(46 * u, bold: true)
        rowLabel = Self.helvetica(40 * u, bold: true)
        rowValue = Self.helvetica(52 * u, bold: true)
        load = Self.helvetica(32 * u, bold: false)
        timestamp = Self.helvetica(30 * u, bold: false)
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
/// The arithmetic stacks rows from the top exactly like the original wallpaper renderer, using a
/// layout unit `u` relative to a 1728 x 1117 pt display so every display gets the same proportions.
public struct DashboardLayout {
    public let size: CGSize
    public let scale: CGFloat
    public let u: CGFloat
    public let fonts: DashboardFonts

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

    public static func unit(for size: CGSize) -> CGFloat {
        // Height cap keeps 16:9 and ultrawide displays from overflowing.
        min(size.width / 1728, size.height / 1117)
    }

    /// Lays out the dashboard for `text`; only the title and address lines influence the geometry.
    public init(size: CGSize, scale: CGFloat, text: DashboardText) {
        self.size = size
        self.scale = scale
        let W = size.width, H = size.height
        let u = Self.unit(for: size)
        self.u = u
        let f = DashboardFonts(u: u)
        fonts = f
        let margin = 90 * u
        let fullWidth = W - 2 * margin

        var y = 64 * u
        title = TextSlot(anchorX: margin, top: y, maxWidth: fullWidth, alignment: .left)
        y += Self.lineHeight(text.title, f.title) + 18 * u

        rule = CGRect(x: margin, y: y, width: 220 * u, height: 6 * u)
        y += 34 * u

        func addressLine(_ line: String?) -> TextSlot? {
            guard let line else { return nil }
            let slot = TextSlot(anchorX: margin, top: y, maxWidth: fullWidth, alignment: .left,
                                baselineShift: BaselineShift.address * u)
            y += Self.lineHeight(line, f.address) + 16 * u
            return slot
        }
        tailscale = addressLine(text.tailscaleLine)
        lan = addressLine(text.lanLine)

        y += 56 * u
        let barW = min(780 * u, fullWidth)
        // Value text sits 6u above the label; its height sets where the chart or bar starts.
        let headerH = Self.lineHeight("0%", f.rowValue)
        func header() -> (TextSlot, TextSlot, CGFloat) {
            let label = TextSlot(anchorX: margin, top: y, maxWidth: barW, alignment: .left)
            let value = TextSlot(anchorX: margin + barW, top: y - 6 * u, maxWidth: barW, alignment: .right,
                                 baselineShift: BaselineShift.rowValue * u)
            return (label, value, y + headerH + 14 * u)
        }

        let chartH = 74 * u
        var top: CGFloat
        (cpuLabel, cpuValue, top) = header()
        cpuChart = CGRect(x: margin, y: top, width: barW, height: chartH)
        y = top + chartH + 46 * u

        (memoryLabel, memoryValue, top) = header()
        memoryChart = CGRect(x: margin, y: top, width: barW, height: chartH)
        y = top + chartH + 46 * u

        let barH = 30 * u
        (diskLabel, diskValue, top) = header()
        diskTrack = CGRect(x: margin, y: top, width: barW, height: barH)
        y = top + barH + 46 * u

        load = TextSlot(anchorX: margin, top: y + 6 * u, maxWidth: fullWidth, alignment: .left,
                        baselineShift: BaselineShift.small * u)

        // Anchored to the bottom-right corner.
        let tsH = Self.lineHeight("Last updated 00:00:00", f.timestamp)
        timestamp = TextSlot(anchorX: W - 60 * u, top: H - 46 * u - tsH - 4, maxWidth: W - 60 * u, alignment: .right,
                             baselineShift: BaselineShift.small * u)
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
