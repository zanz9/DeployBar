import Foundation
import Darwin

/// The lock file is stable across copies, versions and login launches in the
/// same macOS account. Never unlink a locked file: that permits a second inode.
final class SingleInstanceLock {
    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }

    static func acquire(in directory: URL? = nil) throws -> SingleInstanceLock? {
        let base = try directory ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                             appropriateFor: nil, create: true)
            .appendingPathComponent("DeployBar", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let file = base.appendingPathComponent("instance.lock")
        let fd = Darwin.open(file.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let error = errno
            Darwin.close(fd)
            if error == EWOULDBLOCK || error == EAGAIN { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
        }
        return SingleInstanceLock(descriptor: fd)
    }

    deinit { Darwin.close(descriptor) }
}
