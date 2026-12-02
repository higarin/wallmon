import AppKit
import ImageIO
import UniformTypeIdentifiers
import WallmonCore

/// Renders the same layer tree the windows show into a PNG, without a window or display.
@MainActor
public enum OffscreenRenderer {
    public enum Failure: Error { case context, encode }

    /// Draws the dashboard for a `size`-point display at `scale` into an sRGB bitmap.
    /// With `showsStats` off only the background, title and accent rule are drawn.
    public static func image(config: Config, snapshot: Snapshot, size: CGSize, scale: CGFloat,
                             showsStats: Bool = true) throws -> CGImage {
        let layers = DashboardLayers(size: size, scale: scale, config: config, showsStats: showsStats)
        layers.apply(snapshot: snapshot)
        let pw = Int((size.width * scale).rounded()), ph = Int((size.height * scale).rounded())
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure.context }
        // render(in:) ignores the root's flipped geometry, so flip the bitmap context instead.
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        layers.root.layoutIfNeeded()
        layers.root.render(in: ctx)
        guard let image = ctx.makeImage() else { throw Failure.context }
        return image
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure.encode }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw Failure.encode }
    }
}
