import Foundation
#if canImport(Darwin)
import SQLite3
#else
import CSwiftSQLite
#endif

/// A connection to one SQLite database, owned by an actor.
///
/// `SQLiteDatabase` is the only type that touches the C API. Calls are serialized by the actor, the connection is also
/// opened `FULLMUTEX`, and the handle is never returned or stored elsewhere. Statement text is ``SQL``, which can only
/// be a literal; every value is a bound parameter. Rows are copied out as ``SQLiteRow``.
///
/// ```swift
/// let url = FileManager.default.temporaryDirectory.appendingPathComponent("notes.sqlite")
/// let db = try SQLiteDatabase(path: url)
/// try await db.execute("CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, at INTEGER NOT NULL, body TEXT NOT NULL)")
/// try await db.execute("INSERT INTO notes (at, body) VALUES (?, ?)", [Date(), "hello"])
/// ```
///
/// See <doc:OpeningADatabaseSafely> for what opening does and why.
public actor SQLiteDatabase {
    /// How a connection is opened.
    public struct Configuration: Sendable, Equatable {
        /// Whether the connection may write.
        public enum Access: Sendable, Equatable {
            /// Read and write; the file is created if it does not exist.
            case readWrite
            /// Read only, enforced by SQLite; a missing file is an error and is never created.
            case readOnly
        }

        /// The journal mode the connection sets and verifies.
        public enum Journal: Sendable, Equatable {
            /// Write-ahead logging: readers proceed during a write, and a second process can read the same file.
            case wal
            /// The rollback journal.
            case delete
            /// Leave the file's mode alone (it is read, not changed). A read-only connection always behaves this way.
            case unchanged
        }

        /// The `synchronous` level.
        public enum Synchronous: Sendable, Equatable {
            /// `FULL`: a committed transaction survives a power loss. The default.
            case full
            /// `NORMAL`: faster; under WAL a recent commit can be lost on power failure. For rebuildable caches.
            case normal
        }

        /// How long a statement waits for another connection's lock before throwing ``SQLiteError/busy(message:)``:
        /// five seconds, which FleetWatch and VaultMCP already chose. A second process (a CLI) uses the same file.
        public static let defaultBusyTimeout: Duration = .seconds(5)

        /// Read-write (default) or read-only.
        public var access: Access = .readWrite
        /// The mode of a new or existing database file, `0o600` by default. `nil` leaves it to the process umask: a
        /// documented opt-out, not a safe default.
        public var fileMode: Int? = 0o600
        /// Create missing parent directories, with ``directoryMode``. Default `true`.
        public var createParentDirectories: Bool = true
        /// The mode of parent directories this package creates, `0o700` by default. Existing directories are untouched.
        public var directoryMode: Int = 0o700
        /// The journal mode; ``Journal/wal`` by default.
        public var journal: Journal = .wal
        /// The `synchronous` level; ``Synchronous/full`` by default.
        public var synchronous: Synchronous = .full
        /// The busy timeout; ``defaultBusyTimeout`` by default.
        public var busyTimeout: Duration = Configuration.defaultBusyTimeout
        /// Enforce foreign keys. Default `true`.
        public var foreignKeys: Bool = true
        /// A floor for the library version above ``SQLiteVersion/minimumSupported``; it can raise the floor, never lower it.
        public var minimumVersion: Int32 = SQLiteVersion.minimumSupported

        /// The defaults.
        public init() {}

        /// `duration` in whole milliseconds for `sqlite3_busy_timeout`, clamped to 0 and `Int32.max`.
        static func milliseconds(of duration: Duration) -> Int32 {
            let components = duration.components
            guard components.seconds > 0 else { return components.seconds == 0 ? Int32(clamping: components.attoseconds / 1_000_000_000_000_000) : 0 }
            guard components.seconds <= Int64(Int32.max) / 1000 else { return Int32.max }
            return Int32(clamping: components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
        }
    }

    /// What a statement that returns no rows did.
    public struct ExecutionResult: Sendable, Equatable {
        /// Rows inserted, updated or deleted by the statement.
        public let changes: Int
        /// The row id of the most recent insert on this connection.
        public let lastInsertRowID: Int64

        /// Creates a result. Internal since 1.0.0: only the package builds one.
        init(changes: Int, lastInsertRowID: Int64) {
            self.changes = changes
            self.lastInsertRowID = lastInsertRowID
        }
    }

    private enum Target {
        case file(URL)
        case memory
    }

    // Justification: opened FULLMUTEX; only this actor's isolated methods and deinit touch the handle, and it is never returned or stored elsewhere.
    private nonisolated(unsafe) var handle: OpaquePointer?
    private var transactionOpen = false

    // MARK: - Opening

    /// Opens, or creates, the database at `path`.
    ///
    /// For a new file the owner-only file is created *before* SQLite opens it, after the parent directories (mode 0700).
    /// The library version is checked first, so a stale SQLite fails closed before anything is created.
    /// - Parameters:
    ///   - path: the database file. Used literally; it is never interpreted as a URI.
    ///   - configuration: how to open it.
    /// - Throws: ``SQLiteError``: ``SQLiteError/versionTooOld(found:required:)``, ``SQLiteError/permissions(path:message:)``,
    ///   ``SQLiteError/cannotOpen(path:code:message:)``, ``SQLiteError/notADatabase(message:)``.
    public init(path: URL, configuration: Configuration = Configuration()) throws(SQLiteError) {
        try self.init(path: path, configuration: configuration, libraryVersion: SQLiteVersion.libraryVersionNumber)
    }

    init(path: URL, configuration: Configuration, libraryVersion: Int32) throws(SQLiteError) {
        self.handle = try Self.open(.file(path), configuration, libraryVersion)
    }

    private init(memory configuration: Configuration, libraryVersion: Int32) throws(SQLiteError) {
        self.handle = try Self.open(.memory, configuration, libraryVersion)
    }

    /// A private in-memory database, for tests. It has one connection: a second `inMemory()` is a different database.
    /// - Throws: ``SQLiteError``.
    public static func inMemory(configuration: Configuration = Configuration()) throws(SQLiteError) -> SQLiteDatabase {
        try SQLiteDatabase(memory: configuration, libraryVersion: SQLiteVersion.libraryVersionNumber)
    }

    static func inMemory(configuration: Configuration = Configuration(), libraryVersion: Int32) throws(SQLiteError) -> SQLiteDatabase {
        try SQLiteDatabase(memory: configuration, libraryVersion: libraryVersion)
    }

    private static func open(_ target: Target, _ configuration: Configuration, _ libraryVersion: Int32) throws(SQLiteError) -> OpaquePointer {
        try SQLiteVersion.check(libraryVersion: libraryVersion, minimum: configuration.minimumVersion)
        let location: String
        var flags = SQLITE_OPEN_FULLMUTEX
        switch target {
        case .memory:
            location = ":memory:"
            flags |= SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        case .file(let url):
            location = url.path
            switch configuration.access {
            case .readOnly:
                flags |= SQLITE_OPEN_READONLY
            case .readWrite:
                flags |= SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
                if configuration.createParentDirectories {
                    try FilePermissions.createParentDirectories(of: url, mode: configuration.directoryMode)
                }
                if let mode = configuration.fileMode {
                    try FilePermissions.prepareFile(at: url, mode: mode)
                }
            }
        }
        var opened: OpaquePointer?
        let code = sqlite3_open_v2(location, &opened, flags, nil)
        guard code == SQLITE_OK, let connection = opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            if let opened { sqlite3_close_v2(opened) }
            throw .cannotOpen(path: location, code: code, message: message)
        }
        do {
            try configure(connection, target, configuration)
        } catch {
            sqlite3_close_v2(connection)
            throw error
        }
        return connection
    }

    /// Applies and verifies the connection settings. The first statement that reads the file is the journal-mode query, so a
    /// file that is not a database fails here with ``SQLiteError/notADatabase(message:)``.
    private static func configure(_ handle: OpaquePointer, _ target: Target, _ configuration: Configuration) throws(SQLiteError) {
        _ = sqlite3_extended_result_codes(handle, 1)
        let timeout = sqlite3_busy_timeout(handle, Configuration.milliseconds(of: configuration.busyTimeout))
        guard timeout == SQLITE_OK else { throw SQLiteStatement.error(handle, code: timeout) }

        // SQLite does not call the busy handler for every lock this step needs (a connection that holds a read lock is refused at once
        // when it asks to upgrade, to avoid a deadlock), so two connections setting up one new database can see `busy` here despite the
        // timeout. The step is repeated until the timeout has passed, as the busy handler would have done.
        let busyLimit = TimeInterval(Configuration.milliseconds(of: configuration.busyTimeout)) / 1000
        var mode = try retryingWhileBusy(for: busyLimit) { () throws(SQLiteError) in try journalMode(of: handle) }
        if case .file = target, configuration.access == .readWrite {
            let wanted: String?
            switch configuration.journal {
            case .wal: wanted = "wal"
            case .delete: wanted = "delete"
            case .unchanged: wanted = nil
            }
            if let wanted, mode != wanted {
                mode = try retryingWhileBusy(for: busyLimit) { () throws(SQLiteError) in
                    try SQLiteStatement.script(handle, "PRAGMA journal_mode = \(wanted)")
                    return try journalMode(of: handle)
                }
                guard mode == wanted else {
                    throw .step(code: SQLiteResultCode.error, message: "journal mode is \(mode), not the requested \(wanted)")
                }
            }
        }

        let level = configuration.synchronous == .full ? 2 : 1
        try SQLiteStatement.script(handle, "PRAGMA synchronous = \(level)")
        try SQLiteStatement.script(handle, "PRAGMA foreign_keys = \(configuration.foreignKeys ? 1 : 0)")
        let verified = try SQLiteStatement.fetch(handle, "PRAGMA synchronous", [])
        guard try verified.first?.integer(0) == Int64(level) else {
            throw .step(code: SQLiteResultCode.error, message: "synchronous level was not applied")
        }
        let foreign = try SQLiteStatement.fetch(handle, "PRAGMA foreign_keys", [])
        guard try foreign.first?.integer(0) == (configuration.foreignKeys ? 1 : 0) else {
            throw .step(code: SQLiteResultCode.error, message: "foreign_keys was not applied")
        }
    }

    /// Runs `body`, and runs it again while it answers ``SQLiteError/busy(message:)``, with a short growing pause, until `timeout` has passed.
    private static func retryingWhileBusy<T>(for timeout: TimeInterval, _ body: () throws(SQLiteError) -> T) throws(SQLiteError) -> T {
        let deadline = Date().addingTimeInterval(timeout)
        var pause: TimeInterval = 0.001
        var outcome = Result<T, SQLiteError> { () throws(SQLiteError) in try body() }
        while case .failure(.busy) = outcome, Date() < deadline {
            Thread.sleep(forTimeInterval: pause)
            pause = min(pause * 2, 0.05)
            outcome = Result<T, SQLiteError> { () throws(SQLiteError) in try body() }
        }
        return try outcome.get()
    }

    private static func journalMode(of handle: OpaquePointer) throws(SQLiteError) -> String {
        let rows = try SQLiteStatement.fetch(handle, "PRAGMA journal_mode", [])
        guard let row = rows.first else { throw .step(code: SQLiteResultCode.error, message: "no journal mode reported") }
        return try row.text(0).lowercased()
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
    }

    // MARK: - Statements

    private func connection() throws(SQLiteError) -> OpaquePointer {
        guard let handle else { throw .closed }
        return handle
    }

    private static func values(_ parameters: [any SQLiteBindable]) throws(SQLiteError) -> [SQLiteValue] {
        var values: [SQLiteValue] = []
        values.reserveCapacity(parameters.count)
        for parameter in parameters { values.append(try parameter.sqliteValue()) }
        return values
    }

    /// Runs a statement that returns no rows: an insert, update, delete or DDL.
    /// - Parameters:
    ///   - sql: the statement, as a literal.
    ///   - parameters: the values for its `?` markers, in order. The count must match.
    /// - Returns: the rows changed and the last insert's row id.
    /// - Throws: ``SQLiteError``. A statement that returns rows is an error here; use ``query(_:_:)``.
    @discardableResult
    public func execute(_ sql: SQL, _ parameters: [any SQLiteBindable] = []) throws(SQLiteError) -> ExecutionResult {
        let handle = try connection()
        return try SQLiteStatement.execute(handle, sql.text, try Self.values(parameters))
    }

    /// Runs a query and returns every row. It succeeds only if the statement runs to completion: a failure after some rows
    /// throws and returns no partial result.
    /// - Parameters:
    ///   - sql: the statement, as a literal.
    ///   - parameters: the values for its `?` markers, in order.
    /// - Throws: ``SQLiteError``.
    public func query(_ sql: SQL, _ parameters: [any SQLiteBindable] = []) throws(SQLiteError) -> [SQLiteRow] {
        let handle = try connection()
        return try SQLiteStatement.fetch(handle, sql.text, try Self.values(parameters))
    }

    /// Runs a query and maps each row.
    /// - Parameters:
    ///   - sql: the statement, as a literal.
    ///   - parameters: the values for its `?` markers, in order.
    ///   - map: turns one row into a value. It runs on this actor, after the statement has finished.
    /// - Throws: ``SQLiteError``, including any the mapping throws.
    public func query<T: Sendable>(
        _ sql: SQL, _ parameters: [any SQLiteBindable] = [], map: @Sendable (SQLiteRow) throws(SQLiteError) -> T
    ) throws(SQLiteError) -> [T] {
        let rows = try query(sql, parameters)
        var mapped: [T] = []
        mapped.reserveCapacity(rows.count)
        for row in rows { mapped.append(try map(row)) }
        return mapped
    }

    /// Runs a query and maps the first row, or returns `nil` if there are none.
    /// - Parameters:
    ///   - sql: the statement, as a literal.
    ///   - parameters: the values for its `?` markers, in order.
    ///   - map: turns the row into a value.
    /// - Throws: ``SQLiteError``.
    public func first<T: Sendable>(
        _ sql: SQL, _ parameters: [any SQLiteBindable] = [], map: @Sendable (SQLiteRow) throws(SQLiteError) -> T
    ) throws(SQLiteError) -> T? {
        guard let row = try query(sql, parameters).first else { return nil }
        return try map(row)
    }

    /// Runs a query and hands each row to `body` as SQLite produces it, keeping none of them, so memory does not grow
    /// with the size of the result. ``query(_:_:)`` is simpler when the whole result is wanted.
    ///
    /// `body` is synchronous and runs on this actor while the statement is open, so it cannot suspend. A failure after
    /// some rows throws, and `body` has already seen those rows: discard what was built from them.
    ///
    /// Calling this from outside the actor needs a `@Sendable` body. Inside ``readTransaction(_:)`` or
    /// ``transaction(_:)`` the body can add to local variables:
    ///
    /// ```swift
    /// let db = try SQLiteDatabase.inMemory()
    /// let total = try await db.readTransaction { db throws(SQLiteError) in
    ///     var total = 0
    ///     try db.forEachRow("SELECT 1 UNION ALL SELECT 2") { row throws(SQLiteError) in total += try row.int(0) }
    ///     return total
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - sql: the statement, as a literal.
    ///   - parameters: the values for its `?` markers, in order.
    ///   - body: called once for each row, in result order.
    /// - Throws: ``SQLiteError``, including any `body` throws, which stops the walk.
    public func forEachRow(
        _ sql: SQL, _ parameters: [any SQLiteBindable] = [], _ body: (SQLiteRow) throws(SQLiteError) -> Void
    ) throws(SQLiteError) {
        let handle = try connection()
        try SQLiteStatement.forEach(handle, sql.text, try Self.values(parameters), body)
    }

    /// Runs DDL or a multi-statement script that takes no parameters.
    /// - Parameter sql: the script, as a literal.
    /// - Throws: ``SQLiteError``.
    public func executeScript(_ sql: SQL) throws(SQLiteError) {
        try SQLiteStatement.script(try connection(), sql.text)
    }

    // MARK: - Transactions

    /// Runs `body` in a `BEGIN IMMEDIATE` transaction and commits. Any error `body` throws rolls everything back and is
    /// rethrown.
    ///
    /// `BEGIN IMMEDIATE` takes the write lock at the start, so a conflict with another connection is found at once as
    /// ``SQLiteError/busy(message:)`` rather than part-way through. `body` is synchronous and isolated to this actor, so
    /// it cannot suspend while holding the write lock and nothing else interleaves with it.
    /// - Throws: ``SQLiteError/nestedTransaction`` if one is already open, otherwise whatever `body` or the commit throws.
    public func transaction<T: Sendable>(
        _ body: @Sendable (isolated SQLiteDatabase) throws(SQLiteError) -> T
    ) throws(SQLiteError) -> T {
        let handle = try connection()
        guard !transactionOpen else { throw .nestedTransaction }
        try SQLiteStatement.script(handle, "BEGIN IMMEDIATE")
        transactionOpen = true
        defer { transactionOpen = false }
        let result: T
        do {
            result = try body(self)
            try SQLiteStatement.script(handle, "COMMIT")
        } catch {
            // SQLite rolls some failures back itself (a full disk, an I/O error); only roll back if the transaction is still
            // open. If that rollback fails, its error is thrown instead: the file's state is then the more important fact.
            if sqlite3_get_autocommit(handle) == 0 { try SQLiteStatement.script(handle, "ROLLBACK") }
            throw error
        }
        return result
    }

    /// Runs `body` with one unchanging view of the file, without taking the write lock: under WAL, other connections
    /// keep writing and `body` does not see what they commit. Use it for a long read made of several statements.
    ///
    /// The view is taken at the first statement `body` reads with. Writing inside `body` is refused with
    /// ``SQLiteError/readOnly(message:)``. Like ``transaction(_:)``, `body` is synchronous and isolated to this actor.
    ///
    /// A view held for a long time stops the WAL file from being reset, so it grows until the view is released. In a
    /// rollback-journal database the view blocks writers from committing.
    /// - Throws: ``SQLiteError/nestedTransaction`` if a transaction is already open, otherwise whatever `body` throws.
    public func readTransaction<T: Sendable>(
        _ body: @Sendable (isolated SQLiteDatabase) throws(SQLiteError) -> T
    ) throws(SQLiteError) -> T {
        let handle = try connection()
        guard !transactionOpen else { throw .nestedTransaction }
        try SQLiteStatement.script(handle, "PRAGMA query_only = 1")
        transactionOpen = true
        let outcome = Result<T, SQLiteError> { () throws(SQLiteError) in
            try SQLiteStatement.script(handle, "BEGIN DEFERRED")
            return try body(self)
        }
        transactionOpen = false
        // Nothing was written, so rolling back and committing are the same. SQLite may already have ended it itself.
        // Both clean-up steps run before anything is thrown: the connection must not be left refusing writes.
        let ended = Result<Void, SQLiteError> { () throws(SQLiteError) in
            if sqlite3_get_autocommit(handle) == 0 { try SQLiteStatement.script(handle, "ROLLBACK") }
        }
        try SQLiteStatement.script(handle, "PRAGMA query_only = 0")
        try ended.get()
        return try outcome.get()
    }

    // MARK: - Introspection

    /// `PRAGMA user_version`.
    /// - Throws: ``SQLiteError``.
    public func userVersion() throws(SQLiteError) -> Int {
        guard let version = try first("PRAGMA user_version", map: { row throws(SQLiteError) in try row.int(0) }) else {
            throw .step(code: SQLiteResultCode.error, message: "no user_version reported")
        }
        return version
    }

    /// The journal mode in effect, lower-cased: `wal`, `delete`, `memory`, and so on.
    /// - Throws: ``SQLiteError``.
    public func journalMode() throws(SQLiteError) -> String {
        try Self.journalMode(of: try connection())
    }

    /// The names of the tables, excluding SQLite's own, sorted.
    /// - Throws: ``SQLiteError``.
    public func tableNames() throws(SQLiteError) -> [String] {
        try query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND substr(name, 1, 7) != 'sqlite_' ORDER BY name",
            map: { row throws(SQLiteError) in try row.text(0) })
    }

    /// The column names of `table`, in order, or an empty list if there is no such table. The name is bound, never
    /// spliced into the statement.
    /// - Throws: ``SQLiteError``.
    public func columnNames(table: String) throws(SQLiteError) -> [String] {
        try query(
            "SELECT name FROM pragma_table_info(?) ORDER BY cid", [table],
            map: { row throws(SQLiteError) in try row.text(0) })
    }

    /// `PRAGMA integrity_check`: an empty list means the database is sound, otherwise SQLite's findings.
    /// - Throws: ``SQLiteError``.
    public func integrityCheck() throws(SQLiteError) -> [String] {
        let findings = try query("PRAGMA integrity_check", map: { row throws(SQLiteError) in try row.text(0) })
        return findings == ["ok"] ? [] : findings
    }

    // MARK: - Closing

    /// Closes the connection. Idempotent; later calls throw ``SQLiteError/closed``.
    public func close() {
        guard let handle else { return }
        sqlite3_close_v2(handle)
        self.handle = nil
    }
}
