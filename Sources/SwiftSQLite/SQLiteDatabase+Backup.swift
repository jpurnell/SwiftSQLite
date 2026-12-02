import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

extension SQLiteDatabase {
    /// Writes a consistent copy of the database to a new file, owner-only.
    ///
    /// The copy is made with SQLite's `VACUUM INTO`, so it is one committed state of the database, never part of a transaction, even
    /// while another connection or process is writing. It is a plain database file (no `-wal` or `-shm`) and passes
    /// ``integrityCheck()``.
    ///
    /// The copy is written into a private (0700) directory beside the destination, so there is no moment at which it is readable by others;
    /// it is given its mode and then linked into place, so a destination that exists (a file or a link) is refused and left as it was, and a
    /// reader never sees a half-written copy. Missing parent directories
    /// are created with `directoryMode`.
    ///
    /// A backup cannot run inside ``transaction(_:)``.
    /// - Parameters:
    ///   - destination: where to write the copy. It must not exist.
    ///   - fileMode: the copy's mode; owner-only (`0o600`) by default.
    ///   - directoryMode: the mode of any parent directory created; `0o700` by default.
    /// - Throws: ``SQLiteError/cannotOpen(path:code:message:)`` if the destination exists, ``SQLiteError/permissions(path:message:)`` if
    ///   it or its directories cannot be created, or the error SQLite reports. A failed backup leaves no file behind.
    public func backup(to destination: URL, fileMode: Int = 0o600, directoryMode: Int = 0o700) throws(SQLiteError) {
        try FilePermissions.createParentDirectories(of: destination, mode: directoryMode)
        // SQLite writes the copy itself (and refuses a file that already exists, even an empty one), so it writes into a private
        // directory beside the destination, which no one else can enter, and the finished copy is given its mode and linked into place.
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".backup-\(UUID().uuidString)", isDirectory: true)
        try FilePermissions.createPrivateDirectory(at: staging, mode: 0o700)
        let staged = staging.appendingPathComponent("copy")
        defer {
            unlink(staged.path)
            rmdir(staging.path)
        }
        try execute("VACUUM INTO ?", [staged.path])
        try FilePermissions.publish(staged, as: destination, mode: fileMode)
    }
}
