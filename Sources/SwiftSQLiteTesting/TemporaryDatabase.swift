import Foundation
import SwiftSQLite

/// A throwaway database file in its own temporary directory, deleted with everything beside it (the `-wal` and `-shm`
/// files included) when the value is released.
///
/// Keep the value alive for as long as the test uses the database:
///
/// ```swift
/// let holder = try TemporaryDatabase()
/// try await holder.database.execute("CREATE TABLE t (v INTEGER)")
/// ```
public final class TemporaryDatabase: Sendable {
    /// The directory that holds the database file and is removed on release.
    public let directory: URL
    /// The database file inside ``directory``.
    public let path: URL
    /// The connection opened on ``path``.
    public let database: SQLiteDatabase

    /// Creates the directory and opens a database in it.
    /// - Parameter configuration: how to open the main connection. The defaults (WAL, `synchronous = FULL`) apply.
    /// - Throws: ``SQLiteError`` if the directory or the database cannot be created.
    public init(configuration: SQLiteDatabase.Configuration = .init()) throws(SQLiteError) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SwiftSQLiteTesting-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw .permissions(path: directory.path, message: "cannot create the temporary directory")
        }
        let path = directory.appendingPathComponent("test.sqlite")
        self.directory = directory
        self.path = path
        self.database = try SQLiteDatabase(path: path, configuration: configuration)
    }

    /// Opens another connection to the same file, as a second process would.
    /// - Parameter configuration: how to open it.
    /// - Throws: ``SQLiteError``.
    public func openAnother(configuration: SQLiteDatabase.Configuration = .init()) throws(SQLiteError) -> SQLiteDatabase {
        try SQLiteDatabase(path: path, configuration: configuration)
    }

    deinit {
        // Best effort: a directory that is already gone is not a test failure.
        try? FileManager.default.removeItem(at: directory)
    }
}
