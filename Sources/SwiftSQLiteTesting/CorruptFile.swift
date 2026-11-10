import Foundation
import SwiftSQLite

/// Helpers that damage database files for fault-injection tests.
public enum CorruptFile {
    /// Writes a file that is long enough to be read as a database header but is not one. The bytes are a fixed pattern,
    /// so a failure reproduces.
    /// - Throws: ``SQLiteError/permissions(path:message:)`` if the file cannot be written.
    public static func writeNotADatabase(at url: URL, byteCount: Int = 4096) throws(SQLiteError) {
        var bytes = [UInt8](repeating: 0, count: max(byteCount, 100))
        for index in bytes.indices { bytes[index] = UInt8(truncatingIfNeeded: (index &* 37) &+ 11) }
        do {
            try Data(bytes).write(to: url)
        } catch {
            throw .permissions(path: url.path, message: "cannot write the corrupt file")
        }
    }

    /// Cuts the file at `length` bytes, which for a database is usually mid-page.
    /// - Throws: ``SQLiteError/permissions(path:message:)`` if the file cannot be truncated.
    public static func truncate(at url: URL, toLength length: Int) throws(SQLiteError) {
        do {
            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(max(length, 0)))
        } catch {
            throw .permissions(path: url.path, message: "cannot truncate the file")
        }
    }
}
