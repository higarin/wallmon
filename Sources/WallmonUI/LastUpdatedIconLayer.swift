import Foundation
import QuartzCore

/// A "last updated" mark drawn as vector shapes: a small clock face with two hands inside a
/// clockwise circular arrow, so the time next to it reads as the time of the last refresh.
///
/// Lives under a geometry-flipped root, so its own coordinates have the origin at the top left.
/// Built from shape layers only, so the live window and the offscreen renderer draw it
/// identically. It is one of the stats, so the fallback wallpaper does not show it.
public final class LastUpdatedIconLayer: CALayer {
    /// The clock face, both hands and the refresh arc, in one stroke so overlaps are painted once.
    let outline = CAShapeLayer()
    /// The filled arrowhead at the end of the refresh arc.
    let arrowhead = CAShapeLayer()

    public override init() {
        super.init()
        outline.fillColor = nil
        outline.lineCap = .round
        outline.lineJoin = .round
        arrowhead.strokeColor = nil
        for l in [outline, arrowhead] { addSublayer(l) }
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setColor(_ color: CGColor) {
        outline.strokeColor = color
        arrowhead.fillColor = color
    }

    /// Sizes the icon to `frame` and redraws it to fill that square.
    func setGeometry(frame: CGRect) {
        self.frame = frame
        outline.frame = bounds
        arrowhead.frame = bounds
        // Shapes are designed on an 18 x 18 grid and scaled to the laid-out size.
        let k = min(bounds.width, bounds.height) / 18
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let lineWidth: CGFloat = 1.3 * k
        outline.lineWidth = lineWidth

        let arcRadius: CGFloat = 6.8 * k
        let headLength: CGFloat = 3 * k
        let headHalfWidth: CGFloat = 2 * k
        // Angles grow clockwise on screen because the y axis points down. The arc runs from
        // 12 o'clock clockwise to just past 9 o'clock, leaving a gap for the arrowhead.
        let start = -CGFloat.pi / 2
        let end = start + 280 * .pi / 180
        // The round cap would poke past the arrowhead's base, so the stroke stops half a line short.
        let strokeEnd = end - (lineWidth / 2) / arcRadius

        let path = CGMutablePath()
        path.addArc(center: c, radius: arcRadius, startAngle: start, endAngle: strokeEnd, clockwise: false)
        path.addEllipse(in: CGRect(x: c.x - 3.6 * k, y: c.y - 3.6 * k, width: 7.2 * k, height: 7.2 * k))
        // Minute hand pointing up, hour hand pointing right.
        path.move(to: CGPoint(x: c.x, y: c.y - 2.3 * k))
        path.addLine(to: c)
        path.addLine(to: CGPoint(x: c.x + 1.7 * k, y: c.y))
        outline.path = path

        // The arrowhead's base is centered on the arc's end and its tip points along the arc.
        let tip = CGPoint(x: -sin(end), y: cos(end))
        let radial = CGPoint(x: cos(end), y: sin(end))
        let base = CGPoint(x: c.x + arcRadius * radial.x, y: c.y + arcRadius * radial.y)
        let head = CGMutablePath()
        head.move(to: CGPoint(x: base.x + headLength * tip.x, y: base.y + headLength * tip.y))
        head.addLine(to: CGPoint(x: base.x + headHalfWidth * radial.x, y: base.y + headHalfWidth * radial.y))
        head.addLine(to: CGPoint(x: base.x - headHalfWidth * radial.x, y: base.y - headHalfWidth * radial.y))
        head.closeSubpath()
        arrowhead.path = head
    }
}
