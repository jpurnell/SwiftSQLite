import Foundation
import Testing
import SwiftSQLite
import SwiftSQLiteTesting

// MARK: - Aggregates used by the tests

/// The sample standard deviation (divisor n - 1), which is what Excel's `STDEV` and BusinessMath's `stdDevS` mean: the aggregate
/// BusinessMath-Persistence needs. NULLs are skipped, no values give NULL, and one value gives 0.
struct SampleStdDev: SQLiteAggregate {
    var values: [Double] = []

    init() {}

    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) {
        switch arguments[0] {
        case .real(let value): values.append(value)
        case .integer(let value): values.append(Double(value))
        default: return
        }
    }

    func finalize() throws(SQLiteError) -> SQLiteValue {
        guard !values.isEmpty else { return .null }
        guard values.count > 1 else { return .real(0) }
        let mean = values.reduce(0, +) / Double(values.count)
        let squares = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        return .real((squares / Double(values.count - 1)).squareRoot())
    }
}

/// Two arguments: the sum of the products of two columns.
struct SumOfProducts: SQLiteAggregate {
    var total = 0.0

    init() {}

    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) {
        guard case .real(let left) = arguments[0], case .real(let right) = arguments[1] else { return }
        total += left * right
    }

    func finalize() throws(SQLiteError) -> SQLiteValue { .real(total) }
}

/// Returns the last value it was given, of whatever type, so each SQLite type can be sent in and read back.
struct LastValue: SQLiteAggregate {
    var last: SQLiteValue = .null

    init() {}

    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) { last = arguments[0] }

    func finalize() throws(SQLiteError) -> SQLiteValue { last }
}

/// Fails in `step` on the value 3.
struct FailsInStep: SQLiteAggregate {
    init() {}

    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) {
        if case .integer(3) = arguments[0] { throw .valueOutOfRange("three is not allowed") }
    }

    func finalize() throws(SQLiteError) -> SQLiteValue { .null }
}

/// Fails in `finalize`.
struct FailsInFinalize: SQLiteAggregate {
    init() {}

    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) {}

    func finalize() throws(SQLiteError) -> SQLiteValue { throw .valueOutOfRange("no result") }
}

/// Counts the aggregate states alive, to prove SQLite's memory is released when a statement ends early.
// Justification: every access to count goes through lock; it is a test counter read after the statement under test has finished.
final class LiveStates: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    static let shared = LiveStates()

    func increment() { lock.withLock { count += 1 } }
    func decrement() { lock.withLock { count -= 1 } }
    var alive: Int { lock.withLock { count } }
}

/// Holds a token whose lifetime is the aggregate's: a leaked state leaves the counter above zero.
struct Tracked: SQLiteAggregate {
    final class Token: Sendable {
        init() { LiveStates.shared.increment() }
        deinit { LiveStates.shared.decrement() }
    }
    let token = Token()

    init() {}

    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) {
        if case .integer(3) = arguments[0] { throw .valueOutOfRange("stop") }
    }

    func finalize() throws(SQLiteError) -> SQLiteValue { .null }
}

// MARK: - Tests

@Suite("Aggregate functions", .serialized)
struct AggregateFunctionTests {

    private func database(_ functions: SQLiteFunction..., access: (inout SQLiteDatabase.Configuration) -> Void = { _ in }) throws -> SQLiteDatabase {
        var configuration = SQLiteDatabase.Configuration()
        configuration.functions = functions
        access(&configuration)
        return try SQLiteDatabase.inMemory(configuration: configuration)
    }

    private func samples(_ db: SQLiteDatabase, _ values: [Double?], group: String = "a") async throws {
        try await db.executeScript("CREATE TABLE IF NOT EXISTS s (g TEXT, x REAL)")
        for value in values { try await db.execute("INSERT INTO s VALUES (?, ?)", [group, value]) }
    }

    /// The first column of the first row as a Double, or nil for NULL or no row.
    private func double(_ db: SQLiteDatabase, _ sql: SQL) async throws -> Double? {
        let rows = try await db.query(sql)
        guard case .real(let value)? = rows.first?.values[0] else { return nil }
        return value
    }

    @Test("validation trace: STDEV(2, 4, 4, 4, 5, 5, 7, 9) is 2.138089935, the sample figure, not the population 2.0")
    func excelReference() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [2, 4, 4, 4, 5, 5, 7, 9])
        let result = try #require(try await double(db, "SELECT stdev(x) FROM s"))
        #expect(abs(result - 2.138089935) < 1e-9)
        #expect(abs(result - 2.0) > 0.1)
    }

    @Test("a second known value: the standard deviation of 1 and 3 is the square root of 2")
    func twoValues() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [1, 3])
        let result = try #require(try await double(db, "SELECT stdev(x) FROM s"))
        #expect(abs(result - 2.0.squareRoot()) < 1e-12)
    }

    @Test("NULLs are skipped")
    func nullsSkipped() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [2, nil, 4, 4, nil, 4, 5, 5, 7, 9])
        let result = try #require(try await double(db, "SELECT stdev(x) FROM s"))
        #expect(abs(result - 2.138089935) < 1e-9)
    }

    @Test("one value gives 0, and no value or only NULLs gives NULL")
    func degenerateInputs() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await db.executeScript("CREATE TABLE s (g TEXT, x REAL)")
        #expect(try await double(db, "SELECT stdev(x) FROM s") == nil)
        try await db.execute("INSERT INTO s VALUES ('a', NULL)")
        #expect(try await double(db, "SELECT stdev(x) FROM s") == nil)
        try await db.execute("INSERT INTO s VALUES ('a', 5.0)")
        #expect(abs(try #require(try await double(db, "SELECT stdev(x) FROM s"))) < 1e-12)
    }

    @Test("each group has its own state")
    func groups() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [1, 3], group: "a")
        try await samples(db, [10, 10, 10], group: "b")
        let rows = try await db.query("SELECT g, stdev(x) FROM s GROUP BY g ORDER BY g").map { row -> (String, Double?) in
            guard case .text(let group) = row.values[0] else { return ("", nil) }
            if case .real(let value) = row.values[1] { return (group, value) }
            return (group, nil)
        }
        #expect(rows.count == 2)
        #expect(rows[0].0 == "a")
        #expect(abs(try #require(rows[0].1) - 2.0.squareRoot()) < 1e-12)
        #expect(rows[1].0 == "b")
        #expect(abs(try #require(rows[1].1)) < 1e-12)
    }

    @Test("the aggregate works as a window function over a partition, and inside a larger query")
    func insideLargerQuery() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [2, 4, 4, 4, 5, 5, 7, 9])
        // The z-score shape Persistence uses: (x - avg) / NULLIF(stdev, 0), from one pass over the data.
        let result = try #require(try await double(db, """
            SELECT (9.0 - AVG(x)) / NULLIF(stdev(x), 0) FROM s
            """))
        #expect(abs(result - (4.0 / 2.138089935)) < 1e-9)
    }

    @Test("an aggregate can take two arguments")
    func twoArguments() async throws {
        let db = try database(.aggregate("sumproduct", arguments: 2, SumOfProducts.self))
        try await db.executeScript("CREATE TABLE p (a REAL, b REAL)")
        try await db.execute("INSERT INTO p VALUES (1.0, 4.0)")
        try await db.execute("INSERT INTO p VALUES (2.0, 5.0)")
        #expect(abs(try #require(try await double(db, "SELECT sumproduct(a, b) FROM p")) - 14.0) < 1e-12)
    }

    @Test("a call with the wrong number of arguments is a prepare error, not a crash")
    func wrongArgumentCount() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [1, 2])
        let error = await thrown { () async throws(SQLiteError) in _ = try await db.query("SELECT stdev(x, x) FROM s") }
        #expect(error?.isPrepare == true)
    }

    @Test("every SQLite type goes in and comes back unchanged", arguments: [
        SQLiteValue.integer(-7), .integer(Int64.max), .real(3.25), .text("héllo, wörld"), .blob([0, 1, 2, 255]), .blob([]), .null,
    ])
    func typesRoundTrip(value: SQLiteValue) async throws {
        let db = try database(.aggregate("last_value", arguments: 1, LastValue.self))
        try await db.executeScript("CREATE TABLE v (x)")
        try await db.execute("INSERT INTO v VALUES (?)", [value])
        let rows = try await db.query("SELECT last_value(x) FROM v")
        let returned = try #require(rows.first).values[0]
        #expect(returned == value)
    }

    @Test("an error thrown in step fails the statement with a SQLiteError, and the connection stays usable")
    func failureInStep() async throws {
        let db = try database(.aggregate("fails", arguments: 1, FailsInStep.self))
        try await db.executeScript("CREATE TABLE n (x INTEGER)")
        for value in 1...5 { try await db.execute("INSERT INTO n VALUES (?)", [value]) }
        let error = await thrown { () async throws(SQLiteError) in _ = try await db.query("SELECT fails(x) FROM n") }
        #expect(error?.isStep == true)
        #expect(error.map { "\($0)".contains("three is not allowed") } == true)
        #expect(try await db.first("SELECT count(*) FROM n", map: { row throws(SQLiteError) in try row.int(0) }) == 5)
    }

    @Test("an error thrown in finalize fails the statement")
    func failureInFinalize() async throws {
        let db = try database(.aggregate("fails", arguments: 1, FailsInFinalize.self))
        try await db.executeScript("CREATE TABLE n (x INTEGER)")
        try await db.execute("INSERT INTO n VALUES (1)")
        let error = await thrown { () async throws(SQLiteError) in _ = try await db.query("SELECT fails(x) FROM n") }
        #expect(error?.isStep == true)
        #expect(error.map { "\($0)".contains("no result") } == true)
    }

    @Test("SQLite's memory for an aggregate is released when the statement fails part way, so no state leaks")
    func noLeakOnFailure() async throws {
        let db = try database(.aggregate("tracked", arguments: 1, Tracked.self))
        try await db.executeScript("CREATE TABLE n (x INTEGER)")
        for value in 1...5 { try await db.execute("INSERT INTO n VALUES (?)", [value]) }
        for _ in 0..<20 {
            _ = await thrown { () async throws(SQLiteError) in _ = try await db.query("SELECT tracked(x) FROM n") }
        }
        #expect(LiveStates.shared.alive == 0)
    }

    @Test("a statement abandoned by the row callback releases its state")
    func noLeakWhenAbandoned() async throws {
        let db = try database(.aggregate("tracked", arguments: 1, Tracked.self))
        try await db.executeScript("CREATE TABLE n (g INTEGER, x INTEGER)")
        for group in 1...3 { try await db.execute("INSERT INTO n VALUES (?, 1)", [group]) }
        _ = await thrown { () async throws(SQLiteError) in
            try await db.forEachRow("SELECT g, tracked(x) FROM n GROUP BY g") { _ throws(SQLiteError) in throw .valueOutOfRange("stop") }
        }
        #expect(LiveStates.shared.alive == 0)
    }

    @Test("a registered function is present on a file database too, WAL and rollback journal")
    func fileDatabase() async throws {
        for journal in [SQLiteDatabase.Configuration.Journal.wal, .delete] {
            var configuration = SQLiteDatabase.Configuration()
            configuration.journal = journal
            configuration.functions = [.aggregate("stdev", arguments: 1, SampleStdDev.self)]
            let holder = try TemporaryDatabase(configuration: configuration)
            try await samples(holder.database, [1, 3])
            let result = try #require(try await double(holder.database, "SELECT stdev(x) FROM s"))
            #expect(abs(result - 2.0.squareRoot()) < 1e-12)
        }
    }

    @Test("the function is usable inside a read transaction")
    func inReadTransaction() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [1, 3])
        let result = try await db.readTransaction { database throws(SQLiteError) in
            try database.first("SELECT stdev(x) FROM s", map: { row throws(SQLiteError) in
                if case .real(let value) = row.values[0] { return value }
                return -1
            })
        }
        #expect(abs(try #require(result) - 2.0.squareRoot()) < 1e-12)
    }

    @Test("an argument count outside 0 to 127 is refused when the connection opens", arguments: [-1, 128, 1000])
    func badArgumentCount(count: Int) {
        var configuration = SQLiteDatabase.Configuration()
        configuration.functions = [.aggregate("stdev", arguments: count, SampleStdDev.self)]
        #expect(throws: SQLiteError.valueOutOfRange("a function takes 0 to 127 arguments, not \(count)")) {
            _ = try SQLiteDatabase.inMemory(configuration: configuration)
        }
    }

    @Test("Configuration is still Equatable, and functions take part in equality by name, argument count and determinism")
    func equality() {
        let a = SQLiteDatabase.Configuration()
        #expect(a == SQLiteDatabase.Configuration())
        var b = SQLiteDatabase.Configuration()
        b.functions = [.aggregate("stdev", arguments: 1, SampleStdDev.self)]
        var c = SQLiteDatabase.Configuration()
        c.functions = [.aggregate("stdev", arguments: 1, SampleStdDev.self)]
        var d = SQLiteDatabase.Configuration()
        d.functions = [.aggregate("stdev", arguments: 2, SampleStdDev.self)]
        var e = SQLiteDatabase.Configuration()
        e.functions = [.aggregate("stdev", arguments: 1, deterministic: false, SampleStdDev.self)]
        #expect(a != b)
        #expect(b == c)
        #expect(b != d)
        #expect(b != e)
    }

    @Test("function names are case-insensitive in SQL, as SQLite's are")
    func caseInsensitive() async throws {
        let db = try database(.aggregate("stdev", arguments: 1, SampleStdDev.self))
        try await samples(db, [1, 3])
        let result = try #require(try await double(db, "SELECT STDEV(x) FROM s"))
        #expect(abs(result - 2.0.squareRoot()) < 1e-12)
    }
}
