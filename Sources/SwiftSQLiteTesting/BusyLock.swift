import Foundation
import SwiftSQLite

/// Holds the write lock on a database file from a second connection, so a test can prove another writer is refused with
/// ``SQLiteError/busy(message:)`` and recovers when the lock is released.
///
/// The assertion is logical, not timed: while the lock is held the other writer's error is `.busy`; after
/// ``release()`` the same write succeeds.
public final class BusyLock: Sendable {
    private let connection: SQLiteDatabase

    private init(connection: SQLiteDatabase) {
        self.connection = connection
    }

    /// Opens a connection to `path` (leaving its journal mode alone) and runs `BEGIN IMMEDIATE`.
    /// - Throws: ``SQLiteError`` if the file cannot be opened or locked.
    public static func acquire(on path: URL) async throws(SQLiteError) -> BusyLock {
        var configuration = SQLiteDatabase.Configuration()
        configuration.journal = .unchanged
        configuration.createParentDirectories = false
        let connection = try SQLiteDatabase(path: path, configuration: configuration)
        try await connection.execute("BEGIN IMMEDIATE")
        return BusyLock(connection: connection)
    }

    /// Rolls the held transaction back and closes the connection.
    /// - Throws: ``SQLiteError`` if the rollback fails.
    public func release() async throws(SQLiteError) {
        try await connection.execute("ROLLBACK")
        await connection.close()
    }
}
