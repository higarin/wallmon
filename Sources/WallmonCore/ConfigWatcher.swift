import Dispatch
import Foundation

/// Identity of the config file as seen through symlinks; any change means it may have new contents.
public struct FileStamp: Equatable, Sendable {
    public var device: Int32
    public var inode: UInt64
    public var modified: timespec
    public var size: Int64

    /// `nil` when the file does not exist (or a symlink points nowhere).
    public init?(path: String) {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        device = st.st_dev
        inode = st.st_ino
        modified = st.st_mtimespec
        size = st.st_size
    }

    public static func == (a: FileStamp, b: FileStamp) -> Bool {
        a.device == b.device && a.inode == b.inode && a.size == b.size
            && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
    }
}

/// Reloads the config file when it changes and reports the new settings.
///
/// The containing directory is watched because editors usually save by writing a temporary file and
/// renaming it over the original, and symlinked configs are replaced as a whole; the file itself is
/// watched too so in-place writes are seen. Events are debounced, and `check()` is the fallback for a
/// directory that did not exist yet or a watch that was lost. All work happens on `queue`.
public final class ConfigWatcher: @unchecked Sendable {
    public static let debounce = DispatchTimeInterval.milliseconds(200)

    public let path: String
    private let directory: String
    private let queue: DispatchQueue
    private let onChange: (Config) -> Void

    // Confined to `queue`.
    private var stamp: FileStamp?
    private var config: Config
    private var directorySource: DispatchSourceFileSystemObject?
    private var watchedDirectory: FileStamp?
    private var fileSource: DispatchSourceFileSystemObject?
    private var watchedFile: FileStamp?
    private var pending: DispatchWorkItem?

    /// - Parameters:
    ///   - initial: The config already in effect, so only real changes are reported.
    ///   - onChange: Called on `queue` with the newly loaded config.
    public init(path: String = Config.defaultPath, initial: Config, queue: DispatchQueue = .main,
                onChange: @escaping (Config) -> Void) {
        self.path = path
        directory = (path as NSString).deletingLastPathComponent
        self.queue = queue
        self.onChange = onChange
        config = initial
        stamp = FileStamp(path: path)
    }

    /// Starts watching; call on `queue`.
    public func start() {
        dispatchPrecondition(condition: .onQueue(queue))
        openWatches()
    }

    public func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        directorySource?.cancel()
        directorySource = nil
        watchedDirectory = nil
        fileSource?.cancel()
        fileSource = nil
        pending?.cancel()
        pending = nil
    }

    /// Re-stats the file and reloads it if it changed; also re-establishes lost watches.
    /// Call on `queue`.
    public func check() {
        dispatchPrecondition(condition: .onQueue(queue))
        openWatches()
        let now = FileStamp(path: path)
        guard now != stamp else { return }
        stamp = now
        let loaded = Config.load(path: path)
        guard loaded != config else { return }
        config = loaded
        onChange(loaded)
    }

    var isWatchingDirectory: Bool { directorySource != nil }
    var watchedDirectoryInode: UInt64? { directorySource == nil ? nil : watchedDirectory?.inode }

    // MARK: - Private (on `queue`)

    private func scheduleCheck() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.check() }
        pending = work
        queue.asyncAfter(deadline: .now() + Self.debounce, execute: work)
    }

    private func openWatches() {
        // The directory watch also follows one inode; reopen it when the path names another directory.
        let currentDirectory = FileStamp(path: directory)
        if directorySource == nil || currentDirectory?.inode != watchedDirectory?.inode
            || currentDirectory?.device != watchedDirectory?.device {
            directorySource?.cancel()
            directorySource = nil
            watchedDirectory = currentDirectory
            if currentDirectory != nil {
                directorySource = makeSource(directory, mask: [.write, .delete, .rename]) { [weak self] events in
                    guard let self else { return }
                    // A deleted or moved directory can't report further changes; check() reopens it later.
                    if !events.isDisjoint(with: [.delete, .rename]) {
                        directorySource?.cancel()
                        directorySource = nil
                    }
                    scheduleCheck()
                }
            }
        }
        // The file watch follows one inode; reopen it whenever the path points somewhere else.
        let current = FileStamp(path: path)
        if fileSource == nil || current?.inode != watchedFile?.inode || current?.device != watchedFile?.device {
            fileSource?.cancel()
            fileSource = nil
            watchedFile = current
            if current != nil {
                fileSource = makeSource(path, mask: [.write, .extend, .delete, .rename]) { [weak self] _ in
                    self?.scheduleCheck()
                }
            }
        }
    }

    private func makeSource(_ path: String, mask: DispatchSource.FileSystemEvent,
                            handler: @escaping (DispatchSource.FileSystemEvent) -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: queue)
        source.setEventHandler { [unowned source] in handler(source.data) }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}
