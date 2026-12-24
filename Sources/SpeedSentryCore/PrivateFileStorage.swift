import Foundation
import Darwin

/// History and user-requested exports can contain network names and work times.
/// Create replacement files with restrictive permissions before exposing them at
/// their final path, including when replacing a previously world-readable file.
public enum PrivateFileStorage {
    static func prepareDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var status = stat()
        guard lstat(url.path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else {
            throw POSIXError(.ENOTDIR)
        }
        guard chmod(url.path, 0o700) == 0 else { throw currentError() }
    }

    @discardableResult
    static func protectExistingFile(_ url: URL) throws -> Bool {
        var status = stat()
        guard lstat(url.path, &status) == 0 else {
            if errno == ENOENT { return false }
            throw currentError()
        }
        guard status.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
        guard chmod(url.path, 0o600) == 0 else { throw currentError() }
        return true
    }

    public static func write(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw currentError() }
        defer {
            _ = close(descriptor)
            _ = unlink(temporary.path)
        }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw currentError() }
                offset += written
            }
        }
        guard fsync(descriptor) == 0 else { throw currentError() }
        guard rename(temporary.path, url.path) == 0 else { throw currentError() }
    }

    private static func currentError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}
