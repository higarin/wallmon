import QuartzCore
import WallmonCore

/// A filled line chart of a 0-100% history inside a rounded, tinted box.
///
/// Lives under a geometry-flipped root, so its own coordinates have the origin at the top left.
public final class ChartLayer: CALayer {
    let grid = CALayer()
    let area = CAShapeLayer()
    let line = CAShapeLayer()
    let dot = CALayer()
    private var u: CGFloat = 1
    private var series: [Double] = []
    private var capacity = 2

    public override init() {
        super.init()
        masksToBounds = true
        line.fillColor = nil
        line.lineJoin = .round
        line.lineCap = .round
        for l in [grid, area, line, dot] as [CALayer] { addSublayer(l) }
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setColors(foreground: CGColor, accent: CGColor) {
        backgroundColor = foreground.copy(alpha: 0.08)
        grid.backgroundColor = foreground.copy(alpha: 0.18)
        area.fillColor = accent.copy(alpha: 0.25)
        line.strokeColor = accent
        dot.backgroundColor = accent
    }

    /// Sizes the box and its decorations for layout unit `u` on a display of `scale`.
    func setGeometry(frame: CGRect, u: CGFloat, scale: CGFloat) {
        self.frame = frame
        self.u = u
        cornerRadius = 10 * u
        // One device pixel tall, its bottom edge on the 50% line.
        grid.frame = CGRect(x: 0, y: (frame.height / 2 * scale).rounded() / scale - 1 / scale,
                            width: frame.width, height: 1 / scale)
        area.frame = bounds
        line.frame = bounds
        line.lineWidth = 2.5 * u
        let r = 4.5 * u
        dot.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
        dot.cornerRadius = r
        redraw()
    }

    func setSeries(_ series: [Double], capacity: Int) {
        self.series = series
        self.capacity = capacity
        redraw()
    }

    private func redraw() {
        let h = bounds.height
        let points = ChartGeometry.points(series: series, capacity: capacity, width: bounds.width, height: h)
            .map { CGPoint(x: $0.x, y: h - $0.y) }
        // The grid line only appears together with data, as in the original renderer.
        grid.isHidden = points.isEmpty
        dot.isHidden = points.isEmpty
        guard let first = points.first, let last = points.last else {
            area.path = nil
            line.path = nil
            return
        }
        let fill = CGMutablePath()
        fill.move(to: CGPoint(x: first.x, y: h))
        // addLines(between:) would start a new subpath, dropping the bottom-left corner.
        for p in points { fill.addLine(to: p) }
        fill.addLine(to: CGPoint(x: last.x, y: h))
        fill.closeSubpath()
        area.path = fill

        let stroke = CGMutablePath()
        stroke.addLines(between: points)
        line.path = stroke

        dot.position = last
    }
}
