import Foundation
#if canImport(Darwin)
import SQLite3
#else
import CSwiftSQLite
#endif

/// SQLite's "copy this now" destructor, `SQLITE_TRANSIENT`, which the C macro defines as a cast the importer drops.
private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// The prepare, bind, step and finalize sequence over a raw connection. Every function here finishes its statement before
/// returning, so no statement handle and no pointer into SQLite's memory leaves this file.
enum SQLiteStatement {
    /// The last error on `handle`, mapped to a case.
    static func error(_ handle: OpaquePointer, code: Int32) -> SQLiteError {
        let message = String(cString: sqlite3_errmsg(handle))
        return SQLiteError(code: code & 0xFF, extendedCode: sqlite3_extended_errcode(handle), message: message)
    }

    private static func prepare(_ handle: OpaquePointer, _ sql: String) throws(SQLiteError) -> OpaquePointer {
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

    /// Binds text with an explicit byte count (not -1), so a string with an embedded NUL is not cut short. SQLite copies the
    /// bytes (`SQLITE_TRANSIENT`) before the closure returns; the pointer never leaves it.
    private static func bindText(_ statement: OpaquePointer, _ index: Int32, _ text: String, count: Int32) -> Int32 {
        text.withCString { pointer in
            let handle = statement
            return sqlite3_bind_text(handle, index, pointer, count, transient)
        }
    }

    /// Binds a non-empty blob. SQLite copies the bytes (`SQLITE_TRANSIENT`) before the closure returns; the pointer never
    /// leaves it.
    private static func bindBlob(_ statement: OpaquePointer, _ index: Int32, _ bytes: [UInt8]) -> Int32 {
        let length = Int32(clamping: bytes.count)
        return bytes.withUnsafeBytes { buffer in
            let target = statement
            return sqlite3_bind_blob(target, index, buffer.baseAddress, length, transient)
        }
    }

    private static func bind(_ statement: OpaquePointer, _ values: [SQLiteValue]) throws(SQLiteError) {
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
                    // SQLITE_TRANSIENT copies the bytes before this closure returns, so the pointer does not outlive it.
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

    private static func column(_ statement: OpaquePointer, _ index: Int32) throws(SQLiteError) -> SQLiteValue {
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

    /// Runs a statement that returns no rows.
    static func execute(_ handle: OpaquePointer, _ sql: String, _ values: [SQLiteValue]) throws(SQLiteError)
        -> SQLiteDatabase.ExecutionResult {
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
            throw error(handle, code: code)
        }
    }

    /// Runs a statement and collects every row. The statement must finish with `SQLITE_DONE`: a failure after some rows
    /// throws, and the rows read so far are discarded rather than returned as if they were the whole answer.
    static func fetch(_ handle: OpaquePointer, _ sql: String, _ values: [SQLiteValue]) throws(SQLiteError) -> [SQLiteRow] {
        var rows: [SQLiteRow] = []
        try forEach(handle, sql, values) { row in rows.append(row) }
        return rows
    }

    /// Runs a statement and hands each row to `body` as it is stepped, keeping none of them. The statement is finalized
    /// however this returns, including when `body` throws.
    static func forEach(
        _ handle: OpaquePointer, _ sql: String, _ values: [SQLiteValue], _ body: (SQLiteRow) throws(SQLiteError) -> Void
    ) throws(SQLiteError) {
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
        guard code == SQLiteResultCode.done else { throw error(handle, code: code) }
    }

    /// Runs one or more statements with no parameters.
    static func script(_ handle: OpaquePointer, _ sql: String) throws(SQLiteError) {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw error(handle, code: code) }
    }
}
