import Foundation
import Testing
@testable import SwiftSQLite
import SwiftSQLiteTesting

/// The behaviour every connection kind must share. Expected values are literals worked out by hand.
@Suite("SQLiteDatabase contract")
struct ContractTests {
    @Test("execute reports changes and the last inserted row id", arguments: StoreKind.allCases)
    func executeResult(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
        let first = try await db.execute("INSERT INTO t (v) VALUES (?)", ["a"])
        #expect(first == SQLiteDatabase.ExecutionResult(changes: 1, lastInsertRowID: 1))
        let second = try await db.execute("INSERT INTO t (v) VALUES (?), (?)", ["b", "c"])
        #expect(second == SQLiteDatabase.ExecutionResult(changes: 2, lastInsertRowID: 3))
        let update = try await db.execute("UPDATE t SET v = ? WHERE id > ?", ["z", 1])
        #expect(update.changes == 2)
    }

    @Test("every value type round-trips, and integers stay integers", arguments: StoreKind.allCases)
    func roundTrips(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE v (i, r, t, b, n)")
        let blob: [UInt8] = [0, 1, 2, 255, 0, 7]
        try await db.execute("INSERT INTO v VALUES (?, ?, ?, ?, ?)", [Int64.max, 2.5, "h\u{E9}llo \u{1F600}", blob, Optional<Int>.none])
        try await db.execute("INSERT INTO v VALUES (?, ?, ?, ?, ?)", [Int64.min, -0.125, "", [UInt8](), 3])
        let rows = try await db.query("SELECT i, r, t, b, n FROM v ORDER BY rowid")
        #expect(rows.count == 2)
        #expect(try rows[0].integer(0) == 9_223_372_036_854_775_807)
        #expect(try rows[0].real(1).bitPattern == (2.5 as Double).bitPattern)
        #expect(try rows[0].text(2) == "h\u{E9}llo \u{1F600}")
        #expect(try rows[0].blob(3) == blob)
        #expect(rows[0].isNull(4))
        #expect(try rows[1].integer("i") == -9_223_372_036_854_775_808)
        #expect(try rows[1].real("r").bitPattern == (-0.125 as Double).bitPattern)
        #expect(try rows[1].text("t") == "")
        #expect(try rows[1].blob("b") == [])
        #expect(try rows[1].integer("n") == 3)
        #expect(rows[0].columnNames == ["i", "r", "t", "b", "n"])
    }

    @Test("an Int is bound as an integer, never as text", arguments: StoreKind.allCases)
    func intIsInteger(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        let type = try await db.first("SELECT typeof(?)", [3_000_000_000]) { row throws(SQLiteError) in try row.text(0) }
        #expect(type == "integer")
        let boolType = try await db.first("SELECT typeof(?)", [true]) { row throws(SQLiteError) in try row.text(0) }
        #expect(boolType == "integer")
        let int = try await db.first("SELECT ?", [3_000_000_000]) { row throws(SQLiteError) in try row.int(0) }
        #expect(int == 3_000_000_000)
    }

    @Test("a date is bound as whole milliseconds, and REAL seconds is an explicit choice", arguments: StoreKind.allCases)
    func dates(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        let moment = Date(timeIntervalSince1970: 1.5)
        let stored = try await db.first("SELECT ?, typeof(?)", [moment, moment]) { row throws(SQLiteError) in
            (try row.integer(0), try row.text(1), try row.date(0))
        }
        #expect(stored?.0 == 1500)
        #expect(stored?.1 == "integer")
        #expect(stored?.2 == moment)
        let seconds = try await db.first("SELECT ?, typeof(?)", [try moment.sqliteValue(as: .realSeconds), try moment.sqliteValue(as: .realSeconds)]) {
            row throws(SQLiteError) in (try row.real(0), try row.text(1), try row.date(0, as: .realSeconds))
        }
        #expect(seconds?.0.bitPattern == (1.5 as Double).bitPattern)
        #expect(seconds?.1 == "real")
        #expect(seconds?.2 == moment)
    }

    @Test("a date that does not fit throws from execute and writes nothing", arguments: StoreKind.allCases)
    func badDateWritesNothing(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE e (at INTEGER NOT NULL)")
        await #expect(throws: SQLiteError.self) {
            try await db.execute("INSERT INTO e VALUES (?)", [Date(timeIntervalSince1970: 1e300)])
        }
        let count = try await db.first("SELECT COUNT(*) FROM e") { row throws(SQLiteError) in try row.int(0) }
        #expect(count == 0)
    }

    @Test("a hostile string is stored and returned verbatim", arguments: StoreKind.allCases)
    func hostileString(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE x (v TEXT)")
        let hostile = "'; DROP TABLE x; --"
        try await db.execute("INSERT INTO x VALUES (?)", [hostile])
        let back = try await db.query("SELECT v FROM x") { row throws(SQLiteError) in try row.text(0) }
        #expect(back == [hostile])
        #expect(try await db.tableNames() == ["x"])
    }

    @Test("NULL reads: isNull, optional, and a typed read of NULL throws instead of trapping", arguments: StoreKind.allCases)
    func nullHandling(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE n (t TEXT, b BLOB, i INTEGER)")
        try await db.execute("INSERT INTO n VALUES (NULL, NULL, NULL)")
        let row = try #require(try await db.query("SELECT t, b, i FROM n").first)
        #expect(row.isNull(0) && row.isNull(1) && row.isNull(2))
        #expect(try row.optional(0) { r, c throws(SQLiteError) in try r.text(c) } == nil)
        #expect(try row.optional("i") { r, c throws(SQLiteError) in try r.integer(c) } == nil)
        #expect(throws: SQLiteError.typeMismatch(column: 0, expected: "text")) { try row.text(0) }
        #expect(throws: SQLiteError.typeMismatch(column: 1, expected: "blob")) { try row.blob(1) }
        #expect(throws: SQLiteError.typeMismatch(column: 2, expected: "integer")) { try row.integer(2) }
    }

    @Test("a wrong-class read throws typeMismatch and a bad column throws, never traps", arguments: StoreKind.allCases)
    func typeErrors(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        let row = try #require(try await db.query("SELECT 'abc' AS s, 4 AS i, 1.5 AS r, x'00' AS b, 7 AS flag").first)
        #expect(throws: SQLiteError.typeMismatch(column: 0, expected: "integer")) { try row.integer(0) }
        #expect(throws: SQLiteError.typeMismatch(column: 1, expected: "text")) { try row.text(1) }
        #expect(throws: SQLiteError.typeMismatch(column: 2, expected: "integer")) { try row.integer(2) }
        #expect(throws: SQLiteError.typeMismatch(column: 3, expected: "real")) { try row.real(3) }
        #expect(throws: SQLiteError.typeMismatch(column: 4, expected: "boolean (0 or 1)")) { try row.bool(4) }
        #expect(throws: SQLiteError.noSuchColumn("column index 9")) { try row.integer(9) }
        #expect(throws: SQLiteError.noSuchColumn("column index -1")) { try row.text(-1) }
        #expect(throws: SQLiteError.noSuchColumn("nope")) { try row.text("nope") }
    }

    @Test("Int reads are exact and a value outside Int throws")
    func intOverflow() throws {
        // `Int` is 32-bit on arm64_32 (watchOS 10). The conversion is exercised directly with a value outside Int32.
        #expect(throws: SQLiteError.self) { try SQLiteRow.exactInt(3_000_000_000, limit: Int64(Int32.max)) }
        #expect(try SQLiteRow.exactInt(2_147_483_647, limit: Int64(Int32.max)) == 2_147_483_647)
        #expect(try SQLiteRow.exactInt(-2_147_483_648, limit: Int64(Int32.max)) == -2_147_483_648)
    }

    @Test("first returns nil for no rows and the first row otherwise", arguments: StoreKind.allCases)
    func firstRow(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE f (v INTEGER)")
        let none = try await db.first("SELECT v FROM f") { row throws(SQLiteError) in try row.integer(0) }
        #expect(none == nil)
        try await db.execute("INSERT INTO f VALUES (?), (?)", [5, 6])
        let some = try await db.first("SELECT v FROM f ORDER BY v") { row throws(SQLiteError) in try row.integer(0) }
        #expect(some == 5)
    }

    @Test("IN lists and LIMIT are bound, not interpolated", arguments: StoreKind.allCases)
    func inList(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE l (v INTEGER)")
        for value in 1...6 { try await db.execute("INSERT INTO l VALUES (?)", [value]) }
        let wanted = [2, 4, 5]
        let sql: SQL = "SELECT v FROM l WHERE v IN (" + SQL.placeholders(wanted.count) + ") ORDER BY v LIMIT ?"
        let rows = try await db.query(sql, wanted + [2]) { row throws(SQLiteError) in try row.int(0) }
        #expect(rows == [2, 4])
    }

    @Test("the wrong number of parameters throws instead of binding NULL", arguments: StoreKind.allCases)
    func parameterCount(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE p (a, b)")
        await #expect(throws: SQLiteError.self) { try await db.execute("INSERT INTO p VALUES (?, ?)", [1]) }
        await #expect(throws: SQLiteError.self) { try await db.execute("INSERT INTO p VALUES (?, ?)", [1, 2, 3]) }
        let count = try await db.first("SELECT COUNT(*) FROM p") { row throws(SQLiteError) in try row.int(0) }
        #expect(count == 0)
    }

    @Test("errors are mapped: prepare, constraint with its extended code", arguments: StoreKind.allCases)
    func errorMapping(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        let syntax = await thrown { () async throws(SQLiteError) in try await db.query("SELEKT 1") }
        #expect(syntax?.isPrepare == true)
        try await db.execute("CREATE TABLE u (k TEXT UNIQUE NOT NULL)")
        try await db.execute("INSERT INTO u VALUES (?)", ["a"])
        let duplicate = await thrown { () async throws(SQLiteError) in try await db.execute("INSERT INTO u VALUES (?)", ["a"]) }
        #expect(duplicate?.resultCode == 2067) // SQLITE_CONSTRAINT_UNIQUE = 19 | (8 << 8)
        #expect(duplicate?.isConstraint == true)
        let missing = await thrown { () async throws(SQLiteError) in try await db.execute("INSERT INTO u VALUES (NULL)") }
        #expect(missing?.resultCode == 1299) // SQLITE_CONSTRAINT_NOTNULL = 19 | (5 << 8)
        #expect(missing?.isConstraint == true)
    }

    @Test("a statement that returns rows is not accepted by execute", arguments: StoreKind.allCases)
    func executeRejectsRows(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        await #expect(throws: SQLiteError.self) { try await db.execute("SELECT 1") }
    }

    @Test("executeScript runs several statements", arguments: StoreKind.allCases)
    func script(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.executeScript("""
            CREATE TABLE s1 (a);
            CREATE TABLE s2 (b);
            CREATE INDEX s2_b ON s2 (b);
            """)
        #expect(try await db.tableNames() == ["s1", "s2"])
        await #expect(throws: SQLiteError.self) { try await db.executeScript("CREATE TABLE ok (a); NOT SQL;") }
    }

    @Test("foreign keys are enforced by default", arguments: StoreKind.allCases)
    func foreignKeys(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.executeScript("""
            CREATE TABLE parent (id INTEGER PRIMARY KEY);
            CREATE TABLE child (p INTEGER REFERENCES parent (id));
            """)
        await #expect(throws: SQLiteError.self) { try await db.execute("INSERT INTO child VALUES (?)", [99]) }
    }

    @Test("introspection: userVersion, tableNames, columnNames bound, integrityCheck", arguments: StoreKind.allCases)
    func introspection(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        #expect(try await db.userVersion() == 0)
        try await db.execute("CREATE TABLE people (id INTEGER PRIMARY KEY, name TEXT, age INTEGER)")
        #expect(try await db.tableNames() == ["people"])
        #expect(try await db.columnNames(table: "people") == ["id", "name", "age"])
        #expect(try await db.columnNames(table: "people'; DROP TABLE people; --") == [])
        #expect(try await db.tableNames() == ["people"])
        #expect(try await db.integrityCheck() == [])
    }

    @Test("the journal mode and synchronous level are what was asked for, read back", arguments: StoreKind.allCases)
    func connectionSettings(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        let expectedMode: String
        switch kind {
        case .memory: expectedMode = "memory"
        case .fileWAL: expectedMode = "wal"
        case .fileDelete: expectedMode = "delete"
        }
        #expect(try await db.journalMode() == expectedMode)
        let synchronous = try await db.first("PRAGMA synchronous") { row throws(SQLiteError) in try row.int(0) }
        #expect(synchronous == 2) // FULL
        let foreign = try await db.first("PRAGMA foreign_keys") { row throws(SQLiteError) in try row.int(0) }
        #expect(foreign == 1)
    }

    @Test("close is idempotent and later calls throw .closed", arguments: StoreKind.allCases)
    func closing(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE c (a)")
        await db.close()
        await db.close()
        await #expect(throws: SQLiteError.closed) { try await db.query("SELECT 1") }
        await #expect(throws: SQLiteError.closed) { try await db.execute("CREATE TABLE d (a)") }
    }

    @Test("many concurrent writers on one actor all land", arguments: StoreKind.allCases)
    func concurrentWriters(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE w (v INTEGER)")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for value in 0..<50 {
                group.addTask { try await db.execute("INSERT INTO w VALUES (?)", [value]) }
            }
            try await group.waitForAll()
        }
        let result = try await db.first("SELECT COUNT(*), SUM(v) FROM w") { row throws(SQLiteError) in (try row.int(0), try row.int(1)) }
        #expect(result?.0 == 50)
        #expect(result?.1 == 1225) // 0 + 1 + ... + 49
    }
}
