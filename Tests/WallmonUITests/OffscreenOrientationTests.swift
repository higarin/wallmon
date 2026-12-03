import AppKit
import XCTest
import WallmonCore
@testable import WallmonUI

/// Pins the orientation of the offscreen render path (PNG previews and the fallback
/// wallpaper), which decides up/down with its own bitmap-context flip rather than the
/// live view's `isFlipped`. These tests read the rendered pixels directly: the accent
/// rule must sit at its layout position near the panel's top, measured from the top of the
/// image, and the vertically mirrored position must be plain background.
@MainActor
final class OffscreenOrientationTests: XCTestCase {
    private let size = CGSize(width: 1728, height: 1117)
    private let scale: CGFloat = 2

    /// RGB of one pixel, with `y` measured from the top of the image.
    private func pixel(_ image: CGImage, x: Int, yFromTop: Int) -> (r: Int, g: Int, b: Int) {
        let data = image.dataProvider!.data! as Data
        let i = yFromTop * image.bytesPerRow + x * 4
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
    }

    private func assertPixel(_ image: CGImage, x: Int, yFromTop: Int,
                             equals rgb: (r: Int, g: Int, b: Int), _ message: String) {
        let p = pixel(image, x: x, yFromTop: yFromTop)
        XCTAssertLessThanOrEqual(abs(p.r - rgb.r), 2, "\(message): red \(p.r) vs \(rgb.r)")
        XCTAssertLessThanOrEqual(abs(p.g - rgb.g), 2, "\(message): green \(p.g) vs \(rgb.g)")
        XCTAssertLessThanOrEqual(abs(p.b - rgb.b), 2, "\(message): blue \(p.b) vs \(rgb.b)")
    }

    private func assertRuleIsUpright(showsStats: Bool, position: PanelPosition) throws {
        var config = Config()
        config.position = position
        let layers = DashboardLayers(size: size, scale: scale, config: config, showsStats: showsStats)
        layers.apply(snapshot: .sample())
        let rule = layers.rule.frame
        let image = try OffscreenRenderer.image(config: config, snapshot: .sample(),
                                                size: size, scale: scale, showsStats: showsStats)
        let cx = Int((rule.midX * scale).rounded())
        let topY = Int((rule.midY * scale).rounded())
        let mirroredY = image.height - 1 - topY
        // The rule sits just below the title at the panel's top edge, whichever corner holds the panel.
        let panelTop = layers.title.frame.minY
        XCTAssertLessThan(rule.minY - panelTop, 250, "the rule must be near the panel's top at \(position)")
        assertPixel(image, x: cx, yFromTop: topY, equals: (0x4C, 0xC2, 0xFF),
                    "the rule's layout row must be accent colored at \(position)")
        assertPixel(image, x: cx, yFromTop: mirroredY, equals: (0x1F, 0x3A, 0x5F),
                    "the rule's mirrored row must be background at \(position)")
    }

    func testOffscreenRenderPutsTheRuleAtThePanelTop() throws {
        for position in [PanelPosition.topLeft, .bottomRight] {
            try assertRuleIsUpright(showsStats: true, position: position)
        }
    }

    func testFallbackRenderPutsTheRuleAtThePanelTop() throws {
        for position in [PanelPosition.topLeft, .bottomLeft] {
            try assertRuleIsUpright(showsStats: false, position: position)
        }
    }
}
