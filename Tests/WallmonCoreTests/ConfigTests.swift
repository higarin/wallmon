import XCTest
@testable import WallmonCore

final class ConfigTests: XCTestCase {
    func testEmptyTextGivesDefaults() {
        let cfg = Config.parse("")
        XCTAssertEqual(cfg, Config())
        XCTAssertEqual(cfg.background, RGBColor(red: 0x1F, green: 0x3A, blue: 0x5F))
        XCTAssertEqual(cfg.foreground, RGBColor(red: 0xFF, green: 0xFF, blue: 0xFF))
        XCTAssertEqual(cfg.accent, RGBColor(red: 0x4C, green: 0xC2, blue: 0xFF))
        XCTAssertNil(cfg.label)
        XCTAssertTrue(cfg.showTailscaleIP)
        XCTAssertTrue(cfg.showLANIP)
        XCTAssertEqual(cfg.interval, 2)
        XCTAssertEqual(cfg.position, .bottomLeft)
    }

    func testMissingFileGivesDefaults() {
        XCTAssertEqual(Config.load(path: "/nonexistent/wallmon/config"), Config())
    }

    func testLoadReadsFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wallmon-config-\(UUID())")
        try "background = #102030\ninterval = 5\n".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let cfg = Config.load(path: url.path)
        XCTAssertEqual(cfg.background, RGBColor(red: 0x10, green: 0x20, blue: 0x30))
        XCTAssertEqual(cfg.interval, 5)
    }

    // MARK: position

    func testPositionDefaultsToBottomLeft() {
        XCTAssertEqual(Config().position, .bottomLeft)
    }

    func testAllPositionValuesParse() {
        let cases: [(String, PanelPosition)] = [
            ("top-left", .topLeft), ("top-right", .topRight),
            ("bottom-left", .bottomLeft), ("bottom-right", .bottomRight),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(Config.parse("position = \(raw)").position, expected, raw)
        }
    }

    func testInvalidOrMissingPositionKeepsBottomLeft() {
        XCTAssertEqual(Config.parse("position = middle").position, .bottomLeft)
        XCTAssertEqual(Config.parse("position = Top-Left").position, .bottomLeft)
        XCTAssertEqual(Config.parse("position = top-right\nposition = nope").position, .topRight)
        XCTAssertEqual(Config.parse("interval = 3").position, .bottomLeft)
    }

    // MARK: colors

    func testColorsWithAndWithoutHash() {
        let cfg = Config.parse("""
        background = #2D1B4E
        foreground = a0B1c2
        accent=#FFAA00
        """)
        XCTAssertEqual(cfg.background, RGBColor(red: 0x2D, green: 0x1B, blue: 0x4E))
        XCTAssertEqual(cfg.foreground, RGBColor(red: 0xA0, green: 0xB1, blue: 0xC2))
        XCTAssertEqual(cfg.accent, RGBColor(red: 0xFF, green: 0xAA, blue: 0x00))
    }

    func testInvalidColorsKeepDefaults() {
        let cfg = Config.parse("""
        background = #12345
        foreground = #1234567
        accent = #GGGGGG
        """)
        XCTAssertEqual(cfg.background, Config().background)
        XCTAssertEqual(cfg.foreground, Config().foreground)
        XCTAssertEqual(cfg.accent, Config().accent)
    }

    func testColorRejectsSignAndEmpty() {
        XCTAssertNil(RGBColor(hex: "+12345"))
        XCTAssertNil(RGBColor(hex: ""))
        XCTAssertNil(RGBColor(hex: "#"))
        XCTAssertNil(RGBColor(hex: "red"))
    }

    func testHexString() {
        XCTAssertEqual(RGBColor(red: 0x1F, green: 0x3A, blue: 0x5F).hexString, "1f3a5f")
    }

    // MARK: booleans

    func testBooleans() {
        let cfg = Config.parse("show-tailscale-ip = false\nshow-lan-ip = FALSE")
        XCTAssertFalse(cfg.showTailscaleIP)
        XCTAssertFalse(cfg.showLANIP)
        let back = Config.parse("show-tailscale-ip = false\nshow-tailscale-ip = True")
        XCTAssertTrue(back.showTailscaleIP)
    }

    func testInvalidBooleansKeepDefault() {
        let cfg = Config.parse("""
        show-tailscale-ip = no
        show-lan-ip = 0
        """)
        XCTAssertTrue(cfg.showTailscaleIP)
        XCTAssertTrue(cfg.showLANIP)
    }

    // MARK: label

    func testQuotedLabelIsUnquoted() {
        XCTAssertEqual(Config.parse("label = \"m1 build\"").label, "m1 build")
    }

    func testUnquotedLabelKeepsInnerSpaces() {
        XCTAssertEqual(Config.parse("label =   Rack  m1   ").label, "Rack  m1")
    }

    func testLabelWithOnlyLeadingQuoteIsKeptVerbatim() {
        XCTAssertEqual(Config.parse("label = \"m1").label, "\"m1")
    }

    func testSingleQuoteCharacterLabel() {
        XCTAssertEqual(Config.parse("label = \"").label, "\"")
    }

    func testEmptyLabelMeansComputerName() {
        XCTAssertNil(Config.parse("label =").label)
        XCTAssertNil(Config.parse("label = \"\"").label)
    }

    func testLabelMayContainEquals() {
        XCTAssertEqual(Config.parse("label = a=b").label, "a=b")
    }

    // MARK: interval

    func testInterval() {
        XCTAssertEqual(Config.parse("interval = 1").interval, 1)
        XCTAssertEqual(Config.parse("interval = 60").interval, 60)
        XCTAssertEqual(Config.parse("interval=10").interval, 10)
    }

    func testOutOfRangeIntervalKeepsDefault() {
        XCTAssertEqual(Config.parse("interval = 0").interval, 2)
        XCTAssertEqual(Config.parse("interval = 61").interval, 2)
        XCTAssertEqual(Config.parse("interval = -5").interval, 2)
        XCTAssertEqual(Config.parse("interval = 99999999999999999999").interval, 2)
    }

    func testNonIntegerIntervalKeepsDefault() {
        XCTAssertEqual(Config.parse("interval = 2.5").interval, 2)
        XCTAssertEqual(Config.parse("interval = fast").interval, 2)
        XCTAssertEqual(Config.parse("interval =").interval, 2)
        XCTAssertEqual(Config.parse("interval = 5s").interval, 2)
    }

    // MARK: structure

    func testCommentsBlankLinesUnknownKeysAndLinesWithoutEquals() {
        let cfg = Config.parse("""
        # comment = background = #000000

          # indented comment
        no-equals-sign-here
        font-size = 12
        background = #000001
        """)
        var expected = Config()
        expected.background = RGBColor(red: 0, green: 0, blue: 1)
        XCTAssertEqual(cfg, expected)
    }

    func testCRLFLineEndings() {
        let cfg = Config.parse("background = #010203\r\ninterval = 7\r\n")
        XCTAssertEqual(cfg.background, RGBColor(red: 1, green: 2, blue: 3))
        XCTAssertEqual(cfg.interval, 7)
    }

    func testLaterValidValueWinsAndInvalidLaterValueKeepsEarlier() {
        let cfg = Config.parse("""
        background = #111111
        background = #222222
        accent = #333333
        accent = nope
        """)
        XCTAssertEqual(cfg.background, RGBColor(red: 0x22, green: 0x22, blue: 0x22))
        XCTAssertEqual(cfg.accent, RGBColor(red: 0x33, green: 0x33, blue: 0x33))
    }

    func testV0ExampleConfigParses() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("config.example")
        let text = try String(contentsOf: url, encoding: .utf8)
        // The template spells out every default value.
        XCTAssertEqual(Config.parse(text), Config())
    }
}
