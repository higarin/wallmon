import Darwin
import Foundation

/// An exclusive lock file that keeps a second copy of the resident app from running.
///
/// The lock lives as long as this object: the kernel releases it when the descriptor is closed,
/// including when the process dies, so a crash never leaves a stale lock behind.
public final class InstanceLock {
    public let path: String
    private let fd: Int32

    public static var defaultPath: String {
        NSHomeDirectory() + "/Library/Caches/wallmon/wallmon.lock"
    }

    public enum Failure: Error, Equatable {
        /// Another process already holds the lock.
        case held
        /// The lock file or its directory could not be opened or created.
        case unavailable(String)
    }

    /// Takes the lock without waiting, creating the lock file and its directory if needed.
    public init(path: String = InstanceLock.defaultPath) throws {
        self.path = path
        let dir = (path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        } catch {
            throw Failure.unavailable("\(dir): \(error.localizedDescription)")
        }
        let fd = open(path, O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            let e = errno
            throw e == EWOULDBLOCK ? Failure.held : Failure.unavailable("\(path): \(String(cString: strerror(e)))")
        }
        self.fd = fd
    }

    deinit {
        close(fd)
    }
}
