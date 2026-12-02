import AppKit
import XCTest
import WallmonCore
@testable import WallmonUI

@MainActor
final class FallbackWallpaperTests: XCTestCase {
    private let dir = URL(fileURLWithPath: "/tmp/wallmon-test", isDirectory: true)
    private let main = FallbackWallpaper.Display(size: CGSize(width: 1728, height: 1117), scale: 2, isMain: true)

    func testFileNameCarriesColorPixelSizeAndTitleHash() {
        let url = FallbackWallpaper.fileURL(background: WallmonCore.RGBColor(hex: "#1F3A5F")!, display: main, title: "m1", directory: dir)
        XCTAssertEqual(url.path, "/tmp/wallmon-test/fallback-1f3a5f-3456x2234-\(FallbackWallpaper.titleHash("m1")).png")
    }

    func testTitleHashIsStableFNV1a() {
        // Reference values of 32-bit FNV-1a.
        XCTAssertEqual(FallbackWallpaper.titleHash(""), "811c9dc5")
        XCTAssertEqual(FallbackWallpaper.titleHash("a"), "e40c292c")
        XCTAssertEqual(FallbackWallpaper.titleHash("foobar"), "bf9cf968")
        XCTAssertEqual(FallbackWallpaper.titleHash("日本語").count, 8)
    }

    func testSecondaryDisplayOfTheSamePixelSizeSharesTheFile() {
        let other = FallbackWallpaper.Display(size: CGSize(width: 1728, height: 1117), scale: 2, isMain: false)
        let a = FallbackWallpaper.fileURL(background: Config().background, display: main, title: "m1", directory: dir)
        let b = FallbackWallpaper.fileURL(background: Config().background, display: other, title: "m1", directory: dir)
        XCTAssertEqual(a, b)
    }

    func testSecondaryDisplayOfAnotherPixelSizeGetsItsOwnFile() {
        let other = FallbackWallpaper.Display(size: CGSize(width: 1920, height: 1080), scale: 1, isMain: false)
        let url = FallbackWallpaper.fileURL(background: Config().background, display: other, title: "m1", directory: dir)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("fallback-1f3a5f-1920x1080-"))
    }

    func testTitleChangeGetsANewFile() {
        let a = FallbackWallpaper.fileURL(background: Config().background, display: main, title: "m1", directory: dir)
        let b = FallbackWallpaper.fileURL(background: Config().background, display: main, title: "office", directory: dir)
        XCTAssertNotEqual(a, b)
    }

    func testRemoveStaleKeepsOnlyTheCurrentFallbackFiles() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wallmon-stale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        for name in ["fallback-1f3a5f.png", "fallback-000000-1920x1080.png", "fallback-1f3a5f-640x400-0000abcd.png",
                     "config", "other.png"] {
            FileManager.default.createFile(atPath: tmp.appendingPathComponent(name).path, contents: Data())
        }
        FallbackWallpaper.removeStale(in: tmp, keeping: ["fallback-1f3a5f-640x400-0000abcd.png"])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: tmp.path)),
                       ["fallback-1f3a5f-640x400-0000abcd.png", "config", "other.png"])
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
        let url = FallbackWallpaper.fileURL(background: Config().background, display: small, title: "host", directory: tmp)
        try FallbackWallpaper.write(config: Config(), display: small, computerName: "host", to: url)
        try FallbackWallpaper.write(config: Config(), display: small, computerName: "host", to: url)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tmp.path), [url.lastPathComponent])
        let image = try XCTUnwrap(NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 400)
    }
}
