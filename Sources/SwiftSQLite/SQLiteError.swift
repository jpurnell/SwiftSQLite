/// The one error type every SwiftSQLite call throws.
///
/// Each case carries SQLite's own message and result code where there is one. No case ever carries a bound
/// value: SQLite's messages do not include them and this package never formats parameters into an error.
public enum SQLiteError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The file could not be opened.
    case cannotOpen(path: String, code: Int32, message: String)
    /// The file or its parent directory could not be created or restricted.
    case permissions(path: String, message: String)
    /// `SQLITE_BUSY`: another connection held the lock for longer than the busy timeout.
    case busy(message: String)
    /// `SQLITE_LOCKED`: a conflict inside one connection or a shared cache.
    case locked(message: String)
    /// The database or the connection is read-only.
    case readOnly(message: String)
    /// A constraint failed (unique, not-null, foreign key, check). `extendedCode` is SQLite's extended result code.
    case constraint(message: String, extendedCode: Int32)
    /// The file is not a database, or is corrupt (`SQLITE_NOTADB`, `SQLITE_CORRUPT`).
    case notADatabase(message: String)
    /// SQLite rejected the statement text.
    case prepare(message: String)
    /// A value could not be bound at the 1-based parameter `index`.
    case bind(index: Int, message: String)
    /// Stepping a statement ended in anything other than completion.
    case step(code: Int32, message: String)
    /// A row was read as a storage class it does not hold (reading text as an integer, say).
    case typeMismatch(column: Int, expected: String)
    /// A named column does not exist in the row.
    case noSuchColumn(String)
    /// A value does not fit its destination (a date that is not representable, an `Int` overflow, a blob over 2 GiB).
    case valueOutOfRange(String)
    /// The file's `user_version` is newer than the newest migration this build knows.
    case schemaTooNew(stored: Int, supported: Int)
    /// A migration failed; its changes and its version stamp were rolled back.
    case migrationFailed(version: Int, message: String)
    /// The migration list is malformed (a gap, a duplicate, or a version below 1).
    case invalidMigrations(String)
    /// A table or column name is not a plain ASCII identifier.
    case invalidIdentifier(String)
    /// The linked SQLite library is older than the floor. `found` and `required` are `sqlite3_libversion_number()` values.
    case versionTooOld(found: Int32, required: Int32)
    /// `transaction` was called while a transaction was already open on this connection.
    case nestedTransaction
    /// The database has been closed.
    case closed

    /// The SQLite result code behind this error, if there is one.
    public var resultCode: Int32? {
        switch self {
        case .cannotOpen(_, let code, _): return code
        case .step(let code, _): return code
        case .constraint(_, let extended): return extended
        case .busy: return SQLiteResultCode.busy
        case .locked: return SQLiteResultCode.locked
        case .readOnly: return SQLiteResultCode.readOnly
        case .notADatabase: return SQLiteResultCode.notADatabase
        default: return nil
        }
    }

    /// A one-line description with SQLite's message and no values.
    public var description: String {
        switch self {
        case .cannotOpen(let path, let code, let message): return "cannot open \(path) (code \(code)): \(message)"
        case .permissions(let path, let message): return "cannot set permissions on \(path): \(message)"
        case .busy(let message): return "database busy: \(message)"
        case .locked(let message): return "database locked: \(message)"
        case .readOnly(let message): return "database read-only: \(message)"
        case .constraint(let message, let code): return "constraint failed (code \(code)): \(message)"
        case .notADatabase(let message): return "not a database or corrupt: \(message)"
        case .prepare(let message): return "cannot prepare statement: \(message)"
        case .bind(let index, let message): return "cannot bind parameter \(index): \(message)"
        case .step(let code, let message): return "statement failed (code \(code)): \(message)"
        case .typeMismatch(let column, let expected): return "column \(column) is not \(expected)"
        case .noSuchColumn(let name): return "no column named \(name)"
        case .valueOutOfRange(let what): return "value out of range: \(what)"
        case .schemaTooNew(let stored, let supported): return "database schema version \(stored) is newer than the supported \(supported)"
        case .migrationFailed(let version, let message): return "migration \(version) failed: \(message)"
        case .invalidMigrations(let message): return "invalid migrations: \(message)"
        case .invalidIdentifier(let name): return "invalid identifier: \(name)"
        case .versionTooOld(let found, let required):
            return "SQLite \(SQLiteVersion.dotted(found)) is older than the required \(SQLiteVersion.dotted(required))"
        case .nestedTransaction: return "a transaction is already open"
        case .closed: return "the database is closed"
        }
    }
}

/// The primary and extended SQLite result codes this package maps, as plain numbers so the mapping can be tested
/// without a database.
enum SQLiteResultCode {
    static let error: Int32 = 1
    static let busy: Int32 = 5
    static let locked: Int32 = 6
    static let readOnly: Int32 = 8
    static let corrupt: Int32 = 11
    static let constraint: Int32 = 19
    static let notADatabase: Int32 = 26
    static let row: Int32 = 100
    static let done: Int32 = 101
    static let noMemory: Int32 = 7
    static let cannotOpen: Int32 = 14
}

extension SQLiteError {
    /// Maps a failed step or open to the most specific case. The primary code is the low byte of `extendedCode`.
    init(code: Int32, extendedCode: Int32, message: String) {
        switch code & 0xFF {
        case SQLiteResultCode.busy: self = .busy(message: message)
        case SQLiteResultCode.locked: self = .locked(message: message)
        case SQLiteResultCode.readOnly: self = .readOnly(message: message)
        case SQLiteResultCode.constraint: self = .constraint(message: message, extendedCode: extendedCode)
        case SQLiteResultCode.corrupt, SQLiteResultCode.notADatabase: self = .notADatabase(message: message)
        default: self = .step(code: extendedCode, message: message)
        }
    }
}
