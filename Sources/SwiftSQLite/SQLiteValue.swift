import Foundation

/// A value in one of SQLite's five storage classes.
public enum SQLiteValue: Sendable, Equatable {
    /// `INTEGER`, always 64-bit.
    case integer(Int64)
    /// `REAL`.
    case real(Double)
    /// `TEXT`.
    case text(String)
    /// `BLOB`.
    case blob([UInt8])
    /// `NULL`.
    case null
}

/// What can be bound to a `?` parameter.
///
/// `Int` widens to `Int64` and is bound as an integer, never as text. `Bool` is 0 or 1. `Date` is whole milliseconds since
/// the epoch by default and throws rather than storing a wrong value when it does not fit; pass ``SQLiteTimeStorage``
/// through ``Foundation/Date/sqliteValue(as:)`` to store REAL seconds instead.
public protocol SQLiteBindable: Sendable {
    /// The value to bind.
    /// - Throws: ``SQLiteError/valueOutOfRange(_:)`` if the value has no faithful representation.
    func sqliteValue() throws(SQLiteError) -> SQLiteValue
}

extension Int: SQLiteBindable {
    /// Bound as an integer.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { .integer(Int64(self)) }
}
extension Int64: SQLiteBindable {
    /// Bound as an integer.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { .integer(self) }
}
extension Bool: SQLiteBindable {
    /// Bound as 1 or 0.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { .integer(self ? 1 : 0) }
}
extension Double: SQLiteBindable {
    /// Bound as a real.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { .real(self) }
}
extension String: SQLiteBindable {
    /// Bound as text.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { .text(self) }
}
extension Array: SQLiteBindable where Element == UInt8 {
    /// Bound as a blob.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { .blob(self) }
}
extension SQLiteValue: SQLiteBindable {
    /// Bound as it is.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { self }
}
extension Optional: SQLiteBindable where Wrapped: SQLiteBindable {
    /// `nil` binds NULL; a value binds as its wrapped type does.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue {
        switch self {
        case .none: return .null
        case .some(let wrapped): return try wrapped.sqliteValue()
        }
    }
}
extension Date: SQLiteBindable {
    /// Bound as whole milliseconds since 1970, the package default.
    /// - Throws: ``SQLiteError/valueOutOfRange(_:)`` for a date that does not fit.
    public func sqliteValue() throws(SQLiteError) -> SQLiteValue { .integer(try sqliteMilliseconds()) }
}

/// How a `Date` is stored.
public enum SQLiteTimeStorage: Sendable, Equatable {
    /// `INTEGER` whole milliseconds since 1970-01-01T00:00:00Z. The default: integers compare and sort exactly.
    case integerMilliseconds
    /// `REAL` seconds since 1970-01-01T00:00:00Z, with a fraction.
    case realSeconds
}

extension Date {
    /// Whole milliseconds since the epoch, rounded toward negative infinity.
    /// - Throws: ``SQLiteError/valueOutOfRange(_:)`` if the date is not finite or does not fit in 64 bits. It never
    ///   returns a placeholder such as 0: a wrong time that looks valid is worse than a failure.
    public func sqliteMilliseconds() throws(SQLiteError) -> Int64 {
        let milliseconds = (timeIntervalSince1970 * 1000).rounded(.down)
        guard milliseconds.isFinite, let value = Int64(exactly: milliseconds) else {
            throw .valueOutOfRange("date is not representable as milliseconds since 1970")
        }
        return value
    }

    /// Seconds since the epoch as a `Double`, for a store that keeps REAL seconds.
    /// - Throws: ``SQLiteError/valueOutOfRange(_:)`` if the date is not finite.
    public func sqliteSeconds() throws(SQLiteError) -> Double {
        guard timeIntervalSince1970.isFinite else { throw .valueOutOfRange("date is not finite") }
        return timeIntervalSince1970
    }

    /// The value to bind for this date under an explicit storage choice.
    /// - Throws: ``SQLiteError/valueOutOfRange(_:)``.
    public func sqliteValue(as storage: SQLiteTimeStorage) throws(SQLiteError) -> SQLiteValue {
        switch storage {
        case .integerMilliseconds: return .integer(try sqliteMilliseconds())
        case .realSeconds: return .real(try sqliteSeconds())
        }
    }

    /// The date for a stored count of milliseconds since the epoch.
    public init(sqliteMilliseconds milliseconds: Int64) {
        self.init(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    /// The date for a stored count of seconds since the epoch.
    public init(sqliteSeconds seconds: Double) {
        self.init(timeIntervalSince1970: seconds)
    }
}
