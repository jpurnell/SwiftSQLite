import Foundation
#if canImport(Darwin)
import SQLite3
#else
import CSwiftSQLite
#endif

/// The system SQLite library, reached through its C API. The only file, with ``SystemSQLiteConnection`` below it, that imports
/// `SQLite3` or `CSwiftSQLite`; everything above it talks to ``SQLiteEngine``.
struct SystemSQLiteEngine: SQLiteEngine {
    /// The library's version number, `sqlite3_libversion_number()`.
    static var libraryVersionNumber: Int32 { sqlite3_libversion_number() }

    var versionNumber: Int32 { Self.libraryVersionNumber }

    func open(
        _ target: SQLiteOpenTarget, access: SQLiteDatabase.Configuration.Access, busyTimeoutMilliseconds: Int32
    ) throws(SQLiteError) -> any SQLiteConnection {
        let location: String
        var flags = SQLITE_OPEN_FULLMUTEX
        switch target {
        case .memory:
            location = ":memory:"
            flags |= SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        case .file(let url):
            location = url.path
            switch access {
            case .readOnly: flags |= SQLITE_OPEN_READONLY
            case .readWrite: flags |= SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
            }
        }
        var opened: OpaquePointer?
        let code = sqlite3_open_v2(location, &opened, flags, nil)
        guard code == SQLITE_OK, let handle = opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            if let opened { sqlite3_close_v2(opened) }
            throw .cannotOpen(path: location, code: code, message: message)
        }
        // The connection owns the handle from here, so any failure below closes it through the connection's deinit.
        let connection = SystemSQLiteConnection(handle: handle)
        _ = sqlite3_extended_result_codes(handle, 1)
        let timeout = sqlite3_busy_timeout(handle, busyTimeoutMilliseconds)
        guard timeout == SQLITE_OK else { throw SystemSQLiteConnection.error(handle, code: timeout) }
        return connection
    }
}

/// A connection to the system SQLite. Not `Sendable`: the owning actor is its only user.
final class SystemSQLiteConnection: SQLiteConnection {
    // SQLITE_TRANSIENT: SQLite copies the bytes before the bind call returns, so no pointer outlives the call that made it.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private var handle: OpaquePointer?

    init(handle: OpaquePointer) {
        self.handle = handle
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
    }

    func close() {
        guard let handle else { return }
        sqlite3_close_v2(handle)
        self.handle = nil
    }

    private func live() throws(SQLiteError) -> OpaquePointer {
        guard let handle else { throw .closed }
        return handle
    }

    /// The open handle, for the function registration in this module's other engine file.
    func liveHandle() throws(SQLiteError) -> OpaquePointer { try live() }

    var isInTransaction: Bool {
        guard let handle else { return false }
        return sqlite3_get_autocommit(handle) == 0
    }

    // MARK: - Errors

    static func error(_ handle: OpaquePointer, code: Int32) -> SQLiteError {
        let message = String(cString: sqlite3_errmsg(handle))
        return SQLiteError(code: code & 0xFF, extendedCode: sqlite3_extended_errcode(handle), message: message)
    }

    // MARK: - Statements

    private func prepare(_ handle: OpaquePointer, _ sql: String) throws(SQLiteError) -> OpaquePointer {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            let message = String(cString: sqlite3_errmsg(handle))
            // A locked or busy database can fail at prepare too; keep those distinct from a syntax error.
            switch code & 0xFF {
            case SQLiteResultCode.busy, SQLiteResultCode.locked, SQLiteResultCode.noMemory, SQLiteResultCode.notADatabase,
                 SQLiteResultCode.corrupt:
                throw SQLiteError(code: code & 0xFF, extendedCode: sqlite3_extended_errcode(handle), message: message)
            default:
                throw .prepare(message: message)
            }
        }
        return statement
    }

    private func bindText(_ statement: OpaquePointer, _ index: Int32, _ text: String, count: Int32) -> Int32 {
        text.withCString { pointer in
            let handle = statement
            return sqlite3_bind_text(handle, index, pointer, count, Self.transient)
        }
    }

    private func bindBlob(_ statement: OpaquePointer, _ index: Int32, _ bytes: [UInt8]) -> Int32 {
        let length = Int32(clamping: bytes.count)
        return bytes.withUnsafeBytes { buffer in
            let target = statement
            return sqlite3_bind_blob(target, index, buffer.baseAddress, length, Self.transient)
        }
    }

    private func bind(_ statement: OpaquePointer, _ values: [SQLiteValue]) throws(SQLiteError) {
        let expected = Int(sqlite3_bind_parameter_count(statement))
        guard expected == values.count else {
            throw .bind(index: 0, message: "the statement takes \(expected) parameters and \(values.count) were given")
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case .integer(let integer):
                code = sqlite3_bind_int64(statement, index, integer)
            case .real(let real):
                code = sqlite3_bind_double(statement, index, real)
            case .text(let text):
                let count = text.utf8.count
                guard count <= Int(Int32.max) else { throw .valueOutOfRange("text longer than 2 GiB") }
                code = bindText(statement, index, text, count: Int32(count))
            case .blob(let bytes):
                guard bytes.count <= Int(Int32.max) else { throw .valueOutOfRange("blob longer than 2 GiB") }
                if bytes.isEmpty {
                    code = sqlite3_bind_zeroblob(statement, index, 0)
                } else {
                    code = bindBlob(statement, index, bytes)
                }
            case .null:
                code = sqlite3_bind_null(statement, index)
            }
            guard code == SQLITE_OK else {
                throw .bind(index: offset + 1, message: "SQLite result code \(code)")
            }
        }
    }

    private func column(_ statement: OpaquePointer, _ index: Int32) throws(SQLiteError) -> SQLiteValue {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            guard let pointer = sqlite3_column_text(statement, index) else {
                throw .step(code: SQLiteResultCode.noMemory, message: "SQLite returned no text for a TEXT column")
            }
            let count = Int(sqlite3_column_bytes(statement, index))
            return .text(String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self))
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(statement, index))
            guard count > 0 else { return .blob([]) }
            guard let pointer = sqlite3_column_blob(statement, index) else {
                throw .step(code: SQLiteResultCode.noMemory, message: "SQLite returned no bytes for a BLOB column")
            }
            return .blob(Array(UnsafeRawBufferPointer(start: pointer, count: count)))
        default:
            return .null
        }
    }

    // MARK: - SQLiteConnection

    func execute(_ sql: String, _ values: [SQLiteValue]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult {
        let handle = try live()
        let statement = try prepare(handle, sql)
        defer { sqlite3_finalize(statement) }
        try bind(statement, values)
        let code = sqlite3_step(statement)
        switch code {
        case SQLiteResultCode.done:
            return SQLiteDatabase.ExecutionResult(
                changes: Int(sqlite3_changes(handle)), lastInsertRowID: sqlite3_last_insert_rowid(handle))
        case SQLiteResultCode.row:
            throw .step(code: code, message: "the statement returned rows; use query")
        default:
            throw Self.error(handle, code: code)
        }
    }

    func executeBatch(_ sql: String, _ rows: [[SQLiteValue]]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult {
        let handle = try live()
        let statement = try prepare(handle, sql)
        defer { sqlite3_finalize(statement) }
        var changes = 0
        for (offset, values) in rows.enumerated() {
            let bound = Result<Void, SQLiteError> { () throws(SQLiteError) in try bind(statement, values) }
            if case .failure(let error) = bound { throw Self.naming(row: offset + 1, in: error) }
            let code = sqlite3_step(statement)
            switch code {
            case SQLiteResultCode.done:
                changes += Int(sqlite3_changes(handle))
            case SQLiteResultCode.row:
                throw .step(code: code, message: "the statement returned rows; use query")
            default:
                throw Self.error(handle, code: code)
            }
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        return SQLiteDatabase.ExecutionResult(changes: changes, lastInsertRowID: sqlite3_last_insert_rowid(handle))
    }

    /// A bind failure that says which row of a batch it was, so a caller with 10,000 rows is not left to search for the bad one.
    private static func naming(row: Int, in error: SQLiteError) -> SQLiteError {
        guard case .bind(let index, let message) = error else { return error }
        return .bind(index: index, message: "row \(row): \(message)")
    }

    func forEachRow(
        _ sql: String, _ values: [SQLiteValue], _ body: (SQLiteRow) throws(SQLiteError) -> Void
    ) throws(SQLiteError) {
        let handle = try live()
        let statement = try prepare(handle, sql)
        defer { sqlite3_finalize(statement) }
        try bind(statement, values)
        let columnCount = sqlite3_column_count(statement)
        var names: [String] = []
        for index in 0..<columnCount {
            names.append(sqlite3_column_name(statement, index).map { String(cString: $0) } ?? "")
        }
        var code = sqlite3_step(statement)
        while code == SQLiteResultCode.row {
            var row: [SQLiteValue] = []
            row.reserveCapacity(Int(columnCount))
            for index in 0..<columnCount { row.append(try column(statement, index)) }
            try body(SQLiteRow(columnNames: names, values: row))
            code = sqlite3_step(statement)
        }
        guard code == SQLiteResultCode.done else { throw Self.error(handle, code: code) }
    }

    func register(_ function: SQLiteFunction) throws(SQLiteError) {
        try registerAggregate(function)
    }

    func script(_ sql: String) throws(SQLiteError) {
        let handle = try live()
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw Self.error(handle, code: code) }
    }
}
