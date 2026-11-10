import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Creating the database file and its parent directories with the right mode from the start.
///
/// SQLite creates a file with the process umask (typically 0644). Tightening it afterwards leaves a window in which the
/// file, and whatever was written to it, is world-readable. The file is created here, with `open(2)` and an exact mode,
/// *before* SQLite opens it. A zero-length file is a valid empty database. The package never calls `umask`, which is
/// process-global and racy under threads.
enum FilePermissions {
    /// Creates `url` with `mode` if it does not exist, or sets `mode` on it if it does.
    /// - Returns: `true` if the file already existed.
    /// - Throws: ``SQLiteError/permissions(path:message:)`` if it cannot be created or restricted, or
    ///   ``SQLiteError/cannotOpen(path:code:message:)`` if the path is not a regular file.
    @discardableResult
    static func prepareFile(at url: URL, mode: Int) throws(SQLiteError) -> Bool {
        let path = url.path
        guard let permissions = mode_t(exactly: mode), mode >= 0, mode <= 0o7777 else {
            throw .permissions(path: path, message: "invalid file mode")
        }
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, permissions)
        if descriptor >= 0 {
            // `open` applies the umask, which can only remove bits; set the mode exactly.
            let result = fchmod(descriptor, permissions)
            let failure = errno
            close(descriptor)
            guard result == 0 else { throw .permissions(path: path, message: Self.describe(failure)) }
            return false
        }
        guard errno == EEXIST else { throw .permissions(path: path, message: Self.describe(errno)) }
        var info = stat()
        guard stat(path, &info) == 0 else { throw .permissions(path: path, message: Self.describe(errno)) }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw .cannotOpen(path: path, code: SQLiteResultCode.cannotOpen, message: "not a regular file")
        }
        guard chmod(path, permissions) == 0 else { throw .permissions(path: path, message: Self.describe(errno)) }
        return true
    }

    /// Creates the missing ancestors of `url` (never `url` itself), each with exactly `mode`. Directories that already
    /// exist are left as they are.
    /// - Throws: ``SQLiteError/permissions(path:message:)``.
    static func createParentDirectories(of url: URL, mode: Int) throws(SQLiteError) {
        guard let permissions = mode_t(exactly: mode), mode >= 0, mode <= 0o7777 else {
            throw .permissions(path: url.path, message: "invalid directory mode")
        }
        var missing: [String] = []
        var current = url.deletingLastPathComponent()
        while current.path != "/" && !current.path.isEmpty && !Self.exists(current.path) {
            missing.append(current.path)
            current = current.deletingLastPathComponent()
        }
        for path in missing.reversed() {
            if mkdir(path, permissions) != 0 {
                let failure = errno
                guard failure == EEXIST, Self.exists(path) else { throw .permissions(path: path, message: Self.describe(failure)) }
                continue
            }
            guard chmod(path, permissions) == 0 else { throw .permissions(path: path, message: Self.describe(errno)) }
        }
    }

    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0
    }

    private static func describe(_ code: Int32) -> String {
        String(cString: strerror(code))
    }
}
