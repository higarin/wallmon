import XCTest
@testable import WallmonCore

final class ConfigWatcherTests: XCTestCase {
    private var dir: String!
    private var path: String { dir + "/config" }
    private let queue = DispatchQueue(label: "config-watcher-test")
    private var received: [Config] = []
    private var watcher: ConfigWatcher!

    override func setUp() {
        dir = NSTemporaryDirectory() + "wallmon-watch-\(UUID().uuidString)/wallmon"
        received = []
    }

    override func tearDown() {
        queue.sync { watcher?.stop() }
        try? FileManager.default.removeItem(atPath: (dir as NSString).deletingLastPathComponent)
    }

    private func startWatcher() {
        watcher = ConfigWatcher(path: path, initial: Config.load(path: path), queue: queue) { [unowned self] c in
            received.append(c)
        }
        queue.sync { watcher.start() }
    }

    private func write(_ text: String, to p: String) {
        try! text.write(toFile: p, atomically: false, encoding: .utf8)
    }

    /// Waits until `count` configs were reported, then a little longer to catch extra reports.
    private func waitForReports(_ count: Int, timeout: TimeInterval = 2) -> [Config] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if queue.sync(execute: { received.count }) >= count { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.3)
        return queue.sync { received }
    }

    private func makeDir() {
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    func testRenameOverReloadsOnce() {
        makeDir()
        write("background = #000000\n", to: path)
        startWatcher()
        let started = Date()
        // Editor-style save: several writes to a temporary file, then a rename over the original.
        let tmp = dir + "/.config.swp"
        write("background = #112233\n", to: tmp)
        write("background = #112233\ninterval = 5\n", to: tmp)
        XCTAssertEqual(rename(tmp, path), 0)
        let got = waitForReports(1)
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.background, RGBColor(red: 0x11, green: 0x22, blue: 0x33))
        XCTAssertEqual(got.first?.interval, 5)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    func testInPlaceWriteReloads() {
        makeDir()
        write("label = a\n", to: path)
        startWatcher()
        let h = FileHandle(forWritingAtPath: path)!
        h.truncateFile(atOffset: 0)
        h.write(Data("label = b\n".utf8))
        h.closeFile()
        XCTAssertEqual(waitForReports(1).last?.label, "b")
    }

    func testSymlinkSwapAndDeletion() {
        makeDir()
        let a = dir + "/a.conf", b = dir + "/b.conf"
        write("label = from-a\n", to: a)
        write("label = from-b\n", to: b)
        try! FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: a)
        startWatcher()
        // Replace the link itself, as home-manager does.
        let tmpLink = dir + "/config.tmp"
        try! FileManager.default.createSymbolicLink(atPath: tmpLink, withDestinationPath: b)
        XCTAssertEqual(rename(tmpLink, path), 0)
        XCTAssertEqual(waitForReports(1).last?.label, "from-b")

        try! FileManager.default.removeItem(atPath: path)
        let got = waitForReports(2)
        XCTAssertEqual(got.count, 2)
        XCTAssertEqual(got.last, Config(), "a deleted file falls back to defaults")
    }

    func testUnchangedContentIsNotReported() {
        makeDir()
        write("label = same\n", to: path)
        startWatcher()
        let tmp = dir + "/tmp"
        write("label = same\n# comment only\n", to: tmp)
        XCTAssertEqual(rename(tmp, path), 0)
        XCTAssertEqual(waitForReports(1, timeout: 0.8).count, 0)
    }

    func testFallbackCheckPicksUpDirectoryCreatedLater() {
        startWatcher()
        XCTAssertFalse(queue.sync { watcher.isWatchingDirectory })
        makeDir()
        write("show-lan-ip = false\n", to: path)
        // Nothing watches a directory that did not exist; the periodic check finds the file.
        queue.sync { watcher.check() }
        XCTAssertEqual(queue.sync { received.last?.showLANIP }, false)
        XCTAssertTrue(queue.sync { watcher.isWatchingDirectory })

        // From now on the directory watch works too.
        let tmp = dir + "/tmp"
        write("show-lan-ip = true\n", to: tmp)
        XCTAssertEqual(rename(tmp, path), 0)
        XCTAssertEqual(waitForReports(2).last?.showLANIP, true)
    }

    func testRetargetedDirectorySymlinkIsFollowedByTheFallbackCheck() {
        // The config directory is a symlink, as dotfile managers set it up.
        let parent = (dir as NSString).deletingLastPathComponent
        let realA = parent + "/real-a", realB = parent + "/real-b"
        for d in [realA, realB] { try! FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true) }
        write("label = a\n", to: realA + "/config")
        write("label = b\n", to: realB + "/config")
        try! FileManager.default.createSymbolicLink(atPath: dir, withDestinationPath: realA)
        startWatcher()
        let before = queue.sync { watcher.watchedDirectoryInode }
        XCTAssertNotNil(before)

        // Retargeting the link sends no event to the old directory; the periodic check notices.
        let tmpLink = parent + "/link.tmp"
        try! FileManager.default.createSymbolicLink(atPath: tmpLink, withDestinationPath: realB)
        XCTAssertEqual(rename(tmpLink, dir), 0)
        queue.sync { watcher.check() }
        XCTAssertEqual(queue.sync { received.last?.label }, "b")
        let after = queue.sync { watcher.watchedDirectoryInode }
        XCTAssertNotNil(after)
        XCTAssertNotEqual(after, before)

        // Editor-style saves in the new directory are seen without another check.
        let tmp = realB + "/tmp"
        write("label = newer\n", to: tmp)
        XCTAssertEqual(rename(tmp, realB + "/config"), 0)
        XCTAssertEqual(waitForReports(2).last?.label, "newer")
    }
}
