/// A custom aggregate function: one that folds a column of values into one, as `AVG` and `SUM` do.
///
/// SQLite makes a new instance with ``init()`` for each group, calls ``step(_:)`` once per row with that row's arguments, and calls
/// ``finalize()`` once at the end for the result. The instance is used on one thread at a time, inside a statement, so it needs no locking.
///
/// ```swift
/// struct SampleStdDev: SQLiteAggregate {
///     var values: [Double] = []
///     init() {}
///     mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) {
///         if case .real(let value) = arguments[0] { values.append(value) }   // NULLs are skipped
///     }
///     func finalize() throws(SQLiteError) -> SQLiteValue {
///         guard values.count > 1 else { return values.isEmpty ? .null : .real(0) }
///         let mean = values.reduce(0, +) / Double(values.count)
///         let squares = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
///         return .real((squares / Double(values.count - 1)).squareRoot())
///     }
/// }
///
/// var configuration = SQLiteDatabase.Configuration()
/// configuration.functions = [.aggregate("stdev", arguments: 1, SampleStdDev.self)]
/// // SELECT sector, stdev(pe_ratio) FROM equities GROUP BY sector
/// ```
///
/// An error thrown from either method fails the statement that called the function: the caller of `query` or `execute` receives
/// ``SQLiteError/step(code:message:)`` carrying the thrown error's description. It does not crash, and the connection stays usable.
public protocol SQLiteAggregate: Sendable {
    /// A new, empty state for one group.
    init()

    /// Folds one row in.
    /// - Parameter arguments: the call's arguments for this row, as many as the function was registered with. A SQL `NULL` is
    ///   ``SQLiteValue/null``; an aggregate that should ignore NULLs, as the built-in ones do, checks for it.
    /// - Throws: ``SQLiteError``, which fails the statement.
    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError)

    /// The result for the group, after every row has been stepped. Called on a fresh instance when there were no rows at all.
    /// - Throws: ``SQLiteError``, which fails the statement.
    func finalize() throws(SQLiteError) -> SQLiteValue
}

/// A function registered on a connection when it opens, set through ``SQLiteDatabase/Configuration/functions``.
///
/// A function is code, not data: its name is a string literal, so a name never comes from a value at run time. Two functions are equal
/// when their name, argument count and determinism are equal; the type that implements one is not compared.
public struct SQLiteFunction: Sendable, Equatable {
    /// The name SQL calls it by. SQLite compares function names without regard to case.
    public let name: String

    /// How many arguments the function takes, 0 to 127.
    public let argumentCount: Int

    /// Whether the same arguments always give the same result, which lets SQLite use the function in index expressions and
    /// reuse a result within a statement. `true` unless it was registered otherwise.
    public let isDeterministic: Bool

    /// Makes a fresh state for one group. Internal: the one place the generic type is erased.
    let makeState: @Sendable () -> any SQLiteAggregate

    /// An aggregate function backed by a ``SQLiteAggregate`` type.
    /// - Parameters:
    ///   - name: the function's name as SQL writes it, a literal.
    ///   - arguments: how many arguments it takes, 0 to 127. A count outside that range is refused when a connection opens.
    ///   - deterministic: `true` (the default) if equal arguments always give an equal result.
    ///   - type: the type that holds a group's state.
    public static func aggregate<A: SQLiteAggregate>(
        _ name: StaticString, arguments: Int, deterministic: Bool = true, _ type: A.Type
    ) -> SQLiteFunction {
        SQLiteFunction(
            name: name.description, argumentCount: arguments, isDeterministic: deterministic, makeState: { A() })
    }

    /// Equal when the name, argument count and determinism are equal.
    public static func == (lhs: SQLiteFunction, rhs: SQLiteFunction) -> Bool {
        lhs.name == rhs.name && lhs.argumentCount == rhs.argumentCount && lhs.isDeterministic == rhs.isDeterministic
    }
}
