/// SQL text that can only be written as a string *literal*.
///
/// `SQL` conforms to `ExpressibleByStringLiteral` and deliberately not to `ExpressibleByStringInterpolation`, and it has
/// no initializer taking a `String`. A statement such as `"... WHERE id = \(id)"` therefore does not compile, so a value
/// cannot be spliced into a statement by accident: every value goes through a `?` placeholder and a bound parameter.
///
/// ```swift
/// let sql: SQL = "SELECT name FROM users WHERE id = ?"   // fine
/// // let bad: SQL = "SELECT name FROM users WHERE id = \(id)"   // does not compile
/// ```
///
/// Structure can still be dynamic through ``placeholders(_:)`` and ``+(_:_:)``; values never are.
public struct SQL: ExpressibleByStringLiteral, Sendable, Equatable {
    /// The statement text.
    public let text: String

    /// Creates statement text from a string literal.
    public init(stringLiteral value: StaticString) {
        self.text = value.description
    }

    /// Package-internal construction from text the package itself built (a `PRAGMA` with an integer, a bound-less
    /// transaction keyword). Not public: a caller cannot make `SQL` from a `String`.
    init(trusted text: String) {
        self.text = text
    }

    /// `?, ?, ?` for an `IN` list or a multi-row insert: the structure is dynamic, the values are still bound.
    /// - Parameter count: how many markers. Zero or negative gives empty text.
    public static func placeholders(_ count: Int) -> SQL {
        guard count > 0 else { return SQL(trusted: "") }
        return SQL(trusted: Array(repeating: "?", count: count).joined(separator: ", "))
    }

    /// Joins two statements' text.
    public static func + (lhs: SQL, rhs: SQL) -> SQL {
        SQL(trusted: lhs.text + rhs.text)
    }
}

/// A table or column name checked against `[A-Za-z_][A-Za-z0-9_]*` (ASCII only), for the rare piece of DDL that cannot
/// bind a name.
///
/// Internal since 1.0.0: no API accepts one, so a public type would have frozen a promise with no content. The
/// ``SQLiteError/invalidIdentifier(_:)`` case it throws stays public and frozen.
struct SQLIdentifier: Sendable, Equatable {
    /// The validated name.
    let name: String

    /// - Throws: ``SQLiteError/invalidIdentifier(_:)`` for an empty name, a leading digit, or any character outside
    ///   ASCII letters, digits and underscore (non-ASCII letters are rejected).
    init(_ name: String) throws(SQLiteError) {
        guard let first = name.utf8.first, Self.isStart(first) else { throw .invalidIdentifier(name) }
        for byte in name.utf8 where !Self.isStart(byte) && !(byte >= 0x30 && byte <= 0x39) {
            throw .invalidIdentifier(name)
        }
        self.name = name
    }

    private static func isStart(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
    }
}
