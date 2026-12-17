import Foundation
import Testing
import SwiftSQLite
import SwiftSQLiteTesting

/// `forEachRow` reads a result one row at a time; `readTransaction` holds one view of the file without the write lock.
@Suite("Row streaming and read transactions")
struct RowStreamingTests {

    private func numbers(_ kind: StoreKind, count: Int) async throws -> (SQLiteDatabase, TemporaryDatabase?) {
        let (database, holder) = try kind.make()
        try await database.executeScript("CREATE TABLE t (v INTEGER NOT NULL)")
        for value in 1...count {
            try await database.execute("INSERT INTO t (v) VALUES (?)", [value])
        }
        return (database, holder)
    }

    private static func integers(
        _ database: isolated SQLiteDatabase, _ sql: SQL, _ parameters: [any SQLiteBindable] = []
    ) throws(SQLiteError) -> [Int64] {
        var seen: [Int64] = []
        try database.forEachRow(sql, parameters) { row throws(SQLiteError) in
            seen.append(try row.integer(0))
        }
        return seen
    }

    // MARK: forEachRow

    @Test("Every row is visited once, in order, with its column names", arguments: StoreKind.allCases)
    func visitsRowsInOrder(_ kind: StoreKind) async throws {
        let (database, holder) = try await numbers(kind, count: 5)
        defer { withExtendedLifetime(holder) {} }

        let rows = try await database.transaction { database throws(SQLiteError) in
            var rows: [SQLiteRow] = []
            try database.forEachRow("SELECT v AS n, v * ? AS m FROM t ORDER BY v", [10]) { row in rows.append(row) }
            return rows
        }

        #expect(rows.map(\.columnNames) == Array(repeating: ["n", "m"], count: 5))
        #expect(rows.map(\.values) == [1, 2, 3, 4, 5].map { [.integer($0), .integer($0 * 10)] })
    }

    @Test("A result with no rows never calls the body")
    func emptyResult() async throws {
        let (database, _) = try await numbers(.memory, count: 1)
        let seen = try await Self.integers(database, "SELECT v FROM t WHERE v > ?", [100])
        #expect(seen == [])
    }

    @Test("An error from the body stops the walk, is rethrown, and leaves the statement finished")
    func bodyErrorStops() async throws {
        let (database, _) = try await numbers(.memory, count: 5)

        let error = await thrown { () async throws(SQLiteError) in
            _ = try await database.transaction { database throws(SQLiteError) in
                var visited = 0
                try database.forEachRow("SELECT v FROM t ORDER BY v") { _ throws(SQLiteError) in
                    visited += 1
                    if visited == 2 { throw SQLiteError.valueOutOfRange("stop at \(visited)") }
                }
            }
        }

        #expect(error == .valueOutOfRange("stop at 2"))
        // A statement left open would make SQLite refuse to drop the table it reads.
        try await database.executeScript("DROP TABLE t")
        let tables = try await database.tableNames()
        #expect(tables == [])
    }

    @Test("A step that fails part way throws after the rows before it")
    func stepFailurePartWay() async throws {
        let (database, _) = try await numbers(.memory, count: 2)
        // abs of the smallest 64-bit integer overflows, which SQLite reports as an error at that row.
        try await database.execute("INSERT INTO t (v) VALUES (?)", [Int64.min])

        let outcome = await database.walkUntilFailure("SELECT abs(v) FROM t ORDER BY rowid")

        #expect(outcome.visited == [1, 2])
        #expect(outcome.error?.isStep == true)
    }

    @Test("A wrong parameter count is refused")
    func parameterCount() async throws {
        let (database, _) = try await numbers(.memory, count: 1)
        let error = await thrown { () async throws(SQLiteError) in
            try await Self.integers(database, "SELECT v FROM t WHERE v = ?")
        }
        #expect(error == .bind(index: 0, message: "the statement takes 1 parameters and 0 were given"))
    }

    @Test("A closed connection is refused")
    func closedConnection() async throws {
        let (database, _) = try await numbers(.memory, count: 1)
        await database.close()
        let error = await thrown { () async throws(SQLiteError) in
            try await Self.integers(database, "SELECT v FROM t")
        }
        #expect(error == .closed)
    }

    // MARK: readTransaction

    @Test("It returns what the body returns, and a write transaction works afterwards", arguments: StoreKind.allCases)
    func returnsAndReleases(_ kind: StoreKind) async throws {
        let (database, holder) = try await numbers(kind, count: 3)
        defer { withExtendedLifetime(holder) {} }

        let seen = try await database.readTransaction { database throws(SQLiteError) in
            try Self.integers(database, "SELECT v FROM t ORDER BY v")
        }
        #expect(seen == [1, 2, 3])

        _ = try await database.transaction { database throws(SQLiteError) in
            try database.execute("INSERT INTO t (v) VALUES (?)", [4])
        }
        let after = try await Self.integers(database, "SELECT count(*) FROM t")
        #expect(after == [4])
    }

    @Test("It reads while another connection holds the write lock")
    func doesNotTakeTheWriteLock() async throws {
        let (database, holder) = try await numbers(.fileWAL, count: 3)
        let holding = try #require(holder)
        let lock = try await BusyLock.acquire(on: holding.path)

        let seen = try await database.readTransaction { database throws(SQLiteError) in
            try Self.integers(database, "SELECT count(*) FROM t")
        }
        try await lock.release()

        #expect(seen == [3])
    }

    @Test("It keeps one view of the file while another connection commits")
    func holdsOneSnapshot() async throws {
        let (database, holder) = try await numbers(.fileWAL, count: 3)
        let file = try #require(holder).path

        let counts = try await database.readTransaction { database throws(SQLiteError) in
            let before = try Self.integers(database, "SELECT count(*) FROM t")
            do {
                // The raw C API: the body is synchronous, so a second actor cannot be awaited here.
                try RawSQLite.run(file, "INSERT INTO t (v) VALUES (4)")
            } catch {
                throw SQLiteError.step(code: 1, message: "the other writer failed: \(error)")
            }
            let during = try Self.integers(database, "SELECT count(*) FROM t")
            return before + during
        }
        let after = try await Self.integers(database, "SELECT count(*) FROM t")

        #expect(counts == [3, 3])
        #expect(after == [4])
    }

    @Test("A write inside it is refused, and writing works again afterwards", arguments: StoreKind.allCases)
    func refusesWrites(_ kind: StoreKind) async throws {
        let (database, holder) = try await numbers(kind, count: 1)
        defer { withExtendedLifetime(holder) {} }

        let error = await thrown { () async throws(SQLiteError) in
            try await database.readTransaction { database throws(SQLiteError) in
                try database.execute("INSERT INTO t (v) VALUES (?)", [2])
            }
        }

        #expect(error?.isReadOnly == true)
        try await database.execute("INSERT INTO t (v) VALUES (?)", [3])
        let seen = try await Self.integers(database, "SELECT v FROM t ORDER BY v")
        #expect(seen == [1, 3])
    }

    @Test("Neither kind of transaction nests inside a read transaction")
    func noNesting() async throws {
        let (database, _) = try await numbers(.memory, count: 1)

        let read = await thrown { () async throws(SQLiteError) in
            try await database.readTransaction { database throws(SQLiteError) in
                try database.readTransaction { _ in 0 }
            }
        }
        let write = await thrown { () async throws(SQLiteError) in
            try await database.readTransaction { database throws(SQLiteError) in
                try database.transaction { _ in 0 }
            }
        }

        #expect(read == .nestedTransaction)
        #expect(write == .nestedTransaction)
    }
}

extension SQLiteDatabase {
    /// The values a walk saw before it failed, and the failure.
    func walkUntilFailure(_ sql: SQL) -> (visited: [Int64], error: SQLiteError?) {
        var visited: [Int64] = []
        do {
            try forEachRow(sql) { row throws(SQLiteError) in visited.append(try row.integer(0)) }
        } catch {
            return (visited, error)
        }
        return (visited, nil)
    }
}
