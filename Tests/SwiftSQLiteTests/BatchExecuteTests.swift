import Foundation
import Testing
@testable import SwiftSQLite
import SwiftSQLiteTesting

/// `executeBatch`: one statement run once per row of values, prepared a single time. Outside a transaction the whole batch is one
/// atomic unit, so a failure part way leaves nothing behind; inside one it joins the caller's transaction.
@Suite("Batch execute")
struct BatchExecuteTests {

    private func table(_ db: SQLiteDatabase) async throws {
        try await db.executeScript("CREATE TABLE t (id INTEGER PRIMARY KEY, n INTEGER NOT NULL UNIQUE, label TEXT)")
    }

    private func count(_ db: SQLiteDatabase) async throws -> Int {
        try await db.first("SELECT count(*) FROM t", map: { row throws(SQLiteError) in try row.int(0) }) ?? -1
    }

    @Test("validation trace: three rows insert, report 3 changes and the last row id, and are all there afterwards")
    func threeRows() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        let result = try await db.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", [[10, "a"], [20, "b"], [30, "c"]])
        #expect(result.changes == 3)
        #expect(result.lastInsertRowID == 3)
        let labels = try await db.query("SELECT label FROM t ORDER BY n") { row throws(SQLiteError) in try row.text(0) }
        #expect(labels == ["a", "b", "c"])
    }

    @Test("no rows is a no-op that reports nothing changed")
    func emptyBatch() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        let result = try await db.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", [])
        #expect(result.changes == 0)
        #expect(try await count(db) == 0)
    }

    @Test("a failure part way, outside a transaction, leaves no rows behind")
    func atomicOutsideTransaction() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        let rows: [[any SQLiteBindable]] = [[1, "a"], [2, "b"], [2, "duplicate"], [4, "d"]]
        let error = await thrown { () async throws(SQLiteError) in
            _ = try await db.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", rows)
        }
        #expect(error?.isConstraint == true)
        #expect(try await count(db) == 0)
        // And the connection is not stuck in a transaction: a later write works.
        try await db.execute("INSERT INTO t (n, label) VALUES (?, ?)", [9, "ok"])
        #expect(try await count(db) == 1)
    }

    @Test("inside a transaction the batch joins it, and rolling the transaction back undoes the batch")
    func joinsTransaction() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        await #expect(throws: SQLiteError.valueOutOfRange("undo")) {
            try await db.transaction { database throws(SQLiteError) in
                _ = try database.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", [[1, "a"], [2, "b"]])
                throw SQLiteError.valueOutOfRange("undo")
            }
        }
        #expect(try await count(db) == 0)
        try await db.transaction { database throws(SQLiteError) in
            _ = try database.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", [[1, "a"], [2, "b"]])
        }
        #expect(try await count(db) == 2)
    }

    @Test("a row with the wrong number of values names the row, and nothing is written")
    func wrongValueCount() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        let rows: [[any SQLiteBindable]] = [[1, "a"], [2, "b"], [3]]
        let error = await thrown { () async throws(SQLiteError) in
            _ = try await db.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", rows)
        }
        guard case .bind(_, let message)? = error else {
            Issue.record("expected a bind error, got \(String(describing: error))")
            return
        }
        #expect(message.contains("row 3"))
        #expect(try await count(db) == 0)
    }

    @Test("a statement that returns rows is refused, with nothing written")
    func returnsRows() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        let error = await thrown { () async throws(SQLiteError) in _ = try await db.executeBatch("SELECT ?", [[1]]) }
        #expect(error?.isStep == true)
    }

    @Test("NULL, a real, a blob and a date all bind")
    func valueTypes() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await db.executeScript("CREATE TABLE v (a, b, c, d)")
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        try await db.executeBatch("INSERT INTO v VALUES (?, ?, ?, ?)", [[Int?.none, 2.5, [UInt8]([1, 2, 3]), when]])
        let row = try #require(try await db.query("SELECT a, b, c, d FROM v").first)
        #expect(row.values == [.null, .real(2.5), .blob([1, 2, 3]), .integer(1_700_000_000_000)])
    }

    @Test("a batch inside a read transaction is refused")
    func readTransactionRefuses() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        let error = await thrown { () async throws(SQLiteError) in
            try await db.readTransaction { database throws(SQLiteError) in
                _ = try database.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", [[1, "a"]])
            }
        }
        #expect(error?.isReadOnly == true)
        #expect(try await count(db) == 0)
    }

    @Test("a large batch is not limited by SQLite's variable cap, since values bind one row at a time")
    func largeBatch() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await table(db)
        let rows: [[any SQLiteBindable]] = (0..<20_000).map { [$0, "row"] }
        let result = try await db.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", rows)
        #expect(result.changes == 20_000)
        #expect(try await count(db) == 20_000)
    }

    @Test("on a file database the batch is durable across a reopen", arguments: [SQLiteDatabase.Configuration.Journal.wal, .delete])
    func durable(journal: SQLiteDatabase.Configuration.Journal) async throws {
        var configuration = SQLiteDatabase.Configuration()
        configuration.journal = journal
        let holder = try TemporaryDatabase(configuration: configuration)
        try await table(holder.database)
        try await holder.database.executeBatch("INSERT INTO t (n, label) VALUES (?, ?)", [[1, "a"], [2, "b"]])
        await holder.database.close()
        let reopened = try holder.openAnother()
        #expect(try await count(reopened) == 2)
    }
}
