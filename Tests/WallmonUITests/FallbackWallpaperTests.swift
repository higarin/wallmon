import AppKit
import XCTest
import WallmonCore
@testable import WallmonUI

@MainActor
final class FallbackWallpaperTests: XCTestCase {
    private let dir = URL(fileURLWithPath: "/tmp/wallmon-test", isDirectory: true)
    private let main = FallbackWallpaper.Display(size: CGSize(width: 1728, height: 1117), scale: 2, isMain: true)

    func testFileNameCarriesTheBackgroundColor() {
        let url = FallbackWallpaper.fileURL(background: WallmonCore.RGBColor(hex: "#1F3A5F")!, display: main, main: main, directory: dir)
        XCTAssertEqual(url.path, "/tmp/wallmon-test/fallback-1f3a5f.png")
    }

    func testSecondaryDisplayOfTheSamePixelSizeSharesTheFile() {
        let other = FallbackWallpaper.Display(size: CGSize(width: 1728, height: 1117), scale: 2, isMain: false)
        let url = FallbackWallpaper.fileURL(background: Config().background, display: other, main: main, directory: dir)
        XCTAssertEqual(url.lastPathComponent, "fallback-1f3a5f.png")
    }

    func testSecondaryDisplayOfAnotherPixelSizeGetsItsOwnFile() {
        let other = FallbackWallpaper.Display(size: CGSize(width: 1920, height: 1080), scale: 1, isMain: false)
        let url = FallbackWallpaper.fileURL(background: Config().background, display: other, main: main, directory: dir)
        XCTAssertEqual(url.lastPathComponent, "fallback-1f3a5f-1920x1080.png")
    }

    func testTitleOnlyTreeHidesEveryStatsLayer() {
        let layers = DashboardLayers(size: main.size, scale: 2, config: Config(), showsStats: false)
        layers.apply(snapshot: .sample())
        XCTAssertFalse(layers.title.isHidden)
        XCTAssertFalse(layers.rule.isHidden)
        for l in layers.statsLayers { XCTAssertTrue(l.isHidden, "\(l)") }
    }

    func testTitleAndRuleMatchTheLiveLayout() {
        let live = DashboardLayers(size: main.size, scale: 2, config: Config())
        live.apply(snapshot: .sample())
        let fallback = DashboardLayers(size: main.size, scale: 2, config: Config(), showsStats: false)
        fallback.apply(snapshot: FallbackWallpaper.snapshot(computerName: "wallmon-sample"))
        XCTAssertEqual(fallback.title.string as? String, "wallmon-sample")
        XCTAssertEqual(fallback.title.frame, live.title.frame)
        XCTAssertEqual(fallback.rule.frame, live.rule.frame)
    }

    func testRewriteReplacesTheSameFile() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wallmon-fallback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let small = FallbackWallpaper.Display(size: CGSize(width: 320, height: 200), scale: 2, isMain: true)
        let url = FallbackWallpaper.fileURL(background: Config().background, display: small, main: small, directory: tmp)
        try FallbackWallpaper.write(config: Config(), display: small, computerName: "host", to: url)
        try FallbackWallpaper.write(config: Config(), display: small, computerName: "host", to: url)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tmp.path), [url.lastPathComponent])
        let image = try XCTUnwrap(NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 400)
    }
}
