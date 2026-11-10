import Foundation
#if canImport(Darwin)
import SQLite3
#else
import CSwiftSQLite
#endif

/// The raw C API, used by tests as a path to a file's contents that shares no code with the package. A value read here
/// and a value the package reports are two independent witnesses.
enum RawSQLite {
    struct Failure: Error {
        let message: String
    }

    private static func open(_ file: URL) throws -> OpaquePointer {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw Failure(message: "cannot open \(file.path)")
        }
        return handle
    }

    /// Runs one or more statements.
    static func run(_ file: URL, _ sql: String) throws {
        let handle = try open(file)
        defer { sqlite3_close(handle) }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw Failure(message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    /// The first column of the first row, as text.
    static func firstValue(_ file: URL, _ sql: String) throws -> String {
        let handle = try open(file)
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure(message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
            throw Failure(message: "no row")
        }
        return String(cString: text)
    }
}
