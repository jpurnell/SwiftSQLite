import Foundation

/// One result row, copied out of the statement: it holds no pointer into SQLite, so it stays valid after the statement
/// is finalized and can be returned, stored or sent across isolation domains.
///
/// Reads are strict about storage class. Reading text as an integer throws ``SQLiteError/typeMismatch(column:expected:)``;
/// it never traps and never converts silently. A NULL read as anything but through `optional` or `isNull`
/// throws the same way.
public struct SQLiteRow: Sendable, Equatable {
    /// The result column names, in order.
    public let columnNames: [String]
    /// The values, in column order.
    public let values: [SQLiteValue]

    /// Creates a row. The package builds rows from statements; this is public so a domain store's mapping can be tested
    /// without a database.
    public init(columnNames: [String], values: [SQLiteValue]) {
        self.columnNames = columnNames
        self.values = values
    }

    // MARK: By index

    private func value(_ column: Int) throws(SQLiteError) -> SQLiteValue {
        guard values.indices.contains(column) else { throw .noSuchColumn("column index \(column)") }
        return values[column]
    }

    /// The column as a 64-bit integer.
    /// - Throws: ``SQLiteError/typeMismatch(column:expected:)`` unless the column holds an integer.
    public func integer(_ column: Int) throws(SQLiteError) -> Int64 {
        guard case .integer(let value) = try value(column) else { throw .typeMismatch(column: column, expected: "integer") }
        return value
    }

    /// The column as an `Int`, exactly. `Int` is 32 bits on arm64_32 (watchOS 10), so this throws rather than truncates.
    /// - Throws: ``SQLiteError/typeMismatch(column:expected:)``, or ``SQLiteError/valueOutOfRange(_:)`` if it does not fit.
    public func int(_ column: Int) throws(SQLiteError) -> Int {
        try Self.exactInt(try integer(column), limit: Int64(Int.max))
    }

    /// The column as a `Double`.
    /// - Throws: ``SQLiteError/typeMismatch(column:expected:)`` unless the column holds a real.
    public func real(_ column: Int) throws(SQLiteError) -> Double {
        guard case .real(let value) = try value(column) else { throw .typeMismatch(column: column, expected: "real") }
        return value
    }

    /// The column as text.
    /// - Throws: ``SQLiteError/typeMismatch(column:expected:)`` unless the column holds text.
    public func text(_ column: Int) throws(SQLiteError) -> String {
        guard case .text(let value) = try value(column) else { throw .typeMismatch(column: column, expected: "text") }
        return value
    }

    /// The column as a blob.
    /// - Throws: ``SQLiteError/typeMismatch(column:expected:)`` unless the column holds a blob.
    public func blob(_ column: Int) throws(SQLiteError) -> [UInt8] {
        guard case .blob(let value) = try value(column) else { throw .typeMismatch(column: column, expected: "blob") }
        return value
    }

    /// The column as a `Bool`: the integer 0 or 1.
    /// - Throws: ``SQLiteError/typeMismatch(column:expected:)`` for anything else.
    public func bool(_ column: Int) throws(SQLiteError) -> Bool {
        guard case .integer(let value) = try value(column), value == 0 || value == 1 else {
            throw .typeMismatch(column: column, expected: "boolean (0 or 1)")
        }
        return value == 1
    }

    /// The column as a `Date`, read as stored by ``SQLiteTimeStorage``: whole milliseconds by default.
    /// - Parameters:
    ///   - column: the 0-based column index.
    ///   - storage: how the date was stored.
    /// - Throws: ``SQLiteError/typeMismatch(column:expected:)``.
    public func date(_ column: Int, as storage: SQLiteTimeStorage = .integerMilliseconds) throws(SQLiteError) -> Date {
        switch storage {
        case .integerMilliseconds: return Date(sqliteMilliseconds: try integer(column))
        case .realSeconds: return Date(sqliteSeconds: try real(column))
        }
    }

    /// Whether the column is NULL. An out-of-range column is reported as not NULL.
    public func isNull(_ column: Int) -> Bool {
        values.indices.contains(column) && values[column] == .null
    }

    /// Reads a column that may be NULL: `nil` for NULL, otherwise whatever `read` returns.
    public func optional<T>(_ column: Int, _ read: (SQLiteRow, Int) throws(SQLiteError) -> T) throws(SQLiteError) -> T? {
        guard values.indices.contains(column) else { throw .noSuchColumn("column index \(column)") }
        guard values[column] != .null else { return nil }
        return try read(self, column)
    }

    // MARK: By name

    private func index(of name: String) throws(SQLiteError) -> Int {
        guard let index = columnNames.firstIndex(of: name) else { throw .noSuchColumn(name) }
        return index
    }

    /// ``integer(_:)-(Int)`` by column name. A missing name throws ``SQLiteError/noSuchColumn(_:)``.
    public func integer(_ name: String) throws(SQLiteError) -> Int64 { try integer(try index(of: name)) }
    /// ``int(_:)-(Int)`` by column name.
    public func int(_ name: String) throws(SQLiteError) -> Int { try int(try index(of: name)) }
    /// ``real(_:)-(Int)`` by column name.
    public func real(_ name: String) throws(SQLiteError) -> Double { try real(try index(of: name)) }
    /// ``text(_:)-(Int)`` by column name.
    public func text(_ name: String) throws(SQLiteError) -> String { try text(try index(of: name)) }
    /// ``blob(_:)-(Int)`` by column name.
    public func blob(_ name: String) throws(SQLiteError) -> [UInt8] { try blob(try index(of: name)) }
    /// ``bool(_:)-(Int)`` by column name.
    public func bool(_ name: String) throws(SQLiteError) -> Bool { try bool(try index(of: name)) }
    /// ``date(_:as:)-(Int,_)`` by column name.
    public func date(_ name: String, as storage: SQLiteTimeStorage = .integerMilliseconds) throws(SQLiteError) -> Date {
        try date(try index(of: name), as: storage)
    }
    /// ``isNull(_:)-(Int)`` by column name. An unknown name is reported as not NULL.
    public func isNull(_ name: String) -> Bool {
        guard let index = columnNames.firstIndex(of: name) else { return false }
        return isNull(index)
    }
    /// ``optional(_:_:)-(Int,_)`` by column name.
    public func optional<T>(_ name: String, _ read: (SQLiteRow, Int) throws(SQLiteError) -> T) throws(SQLiteError) -> T? {
        try optional(try index(of: name), read)
    }

    /// The `Int` conversion with an injectable limit, so the 32-bit overflow path can be exercised on a 64-bit machine.
    static func exactInt(_ value: Int64, limit: Int64) throws(SQLiteError) -> Int {
        guard value <= limit, value >= -limit - 1, let exact = Int(exactly: value) else {
            throw .valueOutOfRange("integer does not fit in Int")
        }
        return exact
    }
}
