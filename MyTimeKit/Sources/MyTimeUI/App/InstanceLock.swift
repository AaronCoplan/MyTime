import Darwin
import Foundation

/// An exclusive lock on a file in the data directory, so only one copy of the app works on that
/// directory's database at a time. The lock belongs to the open file, so it is released when the
/// lock is released or the process ends, however it ends. The holder writes its process
/// identifier into the file, so a second copy can find the one that is running.
final class InstanceLock {
    static let fileName = ".mytime.lock"

    enum Outcome {
        case acquired(InstanceLock)
        /// Another process holds the lock; its process identifier, when it could be read.
        case heldElsewhere(pid_t?)
    }

    struct Failure: Error, LocalizedError {
        let errorDescription: String?
    }

    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        // Closing the file releases the lock.
        close(descriptor)
    }

    /// Takes the lock without waiting.
    static func acquire(in directory: URL, pid: pid_t = getpid()) throws -> Outcome {
        let url = directory.appendingPathComponent(fileName, isDirectory: false)
        let descriptor = open(url.path(percentEncoded: false), O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw failure("open") }
        if flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            defer { close(descriptor) }
            guard code == EWOULDBLOCK else { throw failure("lock", code: code) }
            return .heldElsewhere(readPID(descriptor))
        }
        let text = Array("\(pid)\n".utf8)
        // Only a hint for a second copy, so a failure to record it is not fatal.
        if ftruncate(descriptor, 0) == 0 {
            _ = text.withUnsafeBytes { pwrite(descriptor, $0.baseAddress, $0.count, 0) }
        }
        return .acquired(InstanceLock(descriptor: descriptor))
    }

    private static func readPID(_ descriptor: Int32) -> pid_t? {
        var buffer = [UInt8](repeating: 0, count: 32)
        let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
        guard count > 0 else { return nil }
        let text = String(decoding: buffer[..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = pid_t(text), pid > 0 else { return nil }
        return pid
    }

    private static func failure(_ step: String, code: Int32 = errno) -> Failure {
        Failure(errorDescription: "Couldn’t \(step) the lock file (\(String(cString: strerror(code))))")
    }
}
