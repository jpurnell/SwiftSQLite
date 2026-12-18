import Foundation

/// Where a connection's data lives.
enum SQLiteOpenTarget: Sendable {
    /// A file on disk, used literally.
    case file(URL)
    /// A private in-memory database.
    case memory
}

/// Whatever executes SQL for ``SQLiteDatabase``: today the system SQLite library, tomorrow possibly a SQLite written in Swift or
/// another SQLite-compatible engine.
///
/// Internal in 1.x. A protocol inferred from one implementation is usually wrong, so it stays private until a second engine has
/// shaped it; see `project/plans/upcoming/EngineSeam.md`.
///
/// ## What an engine must provide
///
/// - **SQLite's SQL dialect and file format.** Everything above the engine (migrations, transactions, the connection settings, backup)
///   is plain SQL: `BEGIN IMMEDIATE`, `PRAGMA user_version`, `PRAGMA journal_mode`, `PRAGMA synchronous`, `PRAGMA foreign_keys`,
///   `PRAGMA cache_size`, `PRAGMA mmap_size`, `PRAGMA query_only`, `PRAGMA integrity_check`, `pragma_table_info`, `VACUUM INTO`.
///   An engine that does not implement one fails to open or to run that feature, and that is intended: the package fails closed.
/// - **SQLite's result codes.** ``SQLiteError`` carries SQLite's numbers (busy is 5, locked 6, read-only 8, corrupt 11, constraint 19,
///   not-a-database 26) and callers switch on them. An engine reports a failure by throwing ``SQLiteError`` built with
///   `SQLiteError(code:extendedCode:message:)`, with the code that SQLite itself would have returned.
/// - **Typed throws.** Every method throws only ``SQLiteError``.
protocol SQLiteEngine: Sendable {
    /// The engine's version in SQLite's `major * 1_000_000 + minor * 1_000 + patch` form, compared with the package's floor before
    /// anything is opened.
    var versionNumber: Int32 { get }

    /// Opens a connection and applies the engine-level settings: extended result codes, and the busy timeout.
    ///
    /// The package creates and permissions the file first, and applies every PRAGMA after this returns, through the connection.
    /// - Parameter busyTimeoutMilliseconds: how long a statement waits for another connection's lock; 0 means not at all.
    func open(
        _ target: SQLiteOpenTarget, access: SQLiteDatabase.Configuration.Access, busyTimeoutMilliseconds: Int32
    ) throws(SQLiteError) -> any SQLiteConnection
}

/// One open connection. Owned and used by a single ``SQLiteDatabase`` actor, so it is not `Sendable`.
protocol SQLiteConnection: AnyObject {
    /// Whether a transaction is open. SQLite ends some transactions itself after a failure (a full disk, an I/O error); the actor asks
    /// before it rolls back.
    var isInTransaction: Bool { get }

    /// Runs a statement that returns no rows.
    func execute(_ sql: String, _ values: [SQLiteValue]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult

    /// Runs one statement once per row of values, preparing it a single time. Returns the total changes and the last inserted row id.
    func executeBatch(_ sql: String, _ rows: [[SQLiteValue]]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult

    /// Runs a statement and calls `body` for each row as it is produced, without holding the whole result.
    func forEachRow(
        _ sql: String, _ values: [SQLiteValue], _ body: (SQLiteRow) throws(SQLiteError) -> Void
    ) throws(SQLiteError)

    /// Runs one or more statements with no parameters and no rows wanted.
    func script(_ sql: String) throws(SQLiteError)

    /// Registers a custom function so that SQL on this connection can call it. Called once per function, straight after the connection
    /// is configured. There is no default: an engine that cannot run custom functions throws, so they are refused and never ignored.
    func register(_ function: SQLiteFunction) throws(SQLiteError)

    /// Releases the connection. Safe to call more than once.
    func close()
}

extension SQLiteConnection {
    /// Every row of a statement, held in memory.
    func fetch(_ sql: String, _ values: [SQLiteValue]) throws(SQLiteError) -> [SQLiteRow] {
        var rows: [SQLiteRow] = []
        try forEachRow(sql, values) { row in rows.append(row) }
        return rows
    }
}
