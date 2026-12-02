import Foundation
import Darwin

/// An open file descriptor owns the lock. Never unlink the file: another
/// launcher may already have it open. The kernel releases it even after a crash.
final class InstanceLock {
    enum Attempt {
        case acquired(InstanceLock)
        case busy(pid_t?)
    }

    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }
    deinit { close(descriptor) }

    static func acquire(at url: URL) throws -> Attempt {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var owned = false
        defer { if !owned { close(descriptor) } }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            if code == EWOULDBLOCK || code == EAGAIN {
                var bytes = [UInt8](repeating: 0, count: 32)
                let count = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
                let value = count > 0 ? String(decoding: bytes.prefix(count), as: UTF8.self) : ""
                let owner = pid_t(value.trimmingCharacters(in: .whitespacesAndNewlines))
                return .busy(owner.flatMap { $0 > 0 ? $0 : nil })
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard ftruncate(descriptor, 0) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let bytes = Array("\(getpid())\n".utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes {
                pwrite(descriptor, $0.baseAddress!.advanced(by: offset), $0.count - offset, off_t(offset))
            }
            if written < 0 && errno == EINTR { continue }
            guard written > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            offset += written
        }
        owned = true
        return .acquired(InstanceLock(descriptor: descriptor))
    }
}
