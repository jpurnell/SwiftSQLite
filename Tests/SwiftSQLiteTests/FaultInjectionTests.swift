import Foundation
import Testing
@testable import SwiftSQLite
import SwiftSQLiteTesting

@Suite("Fault injection")
struct FaultInjectionTests {
    @Test("a writer blocked by another connection's BEGIN IMMEDIATE throws .busy, and succeeds once the lock is released")
    func busy() async throws {
        let holder = try TemporaryDatabase()
        try await holder.database.execute("CREATE TABLE t (v INTEGER)")
        var configuration = SQLiteDatabase.Configuration()
        configuration.busyTimeout = .milliseconds(20)
        let writer = try holder.openAnother(configuration: configuration)

        let lock = try await BusyLock.acquire(on: holder.path)
        let blocked = await thrown { () async throws(SQLiteError) in try await writer.execute("INSERT INTO t VALUES (?)", [1]) }
        #expect(blocked?.isBusy == true)
        // A reader is not blocked under WAL.
        let whileLocked = try await writer.first("SELECT COUNT(*) FROM t") { row throws(SQLiteError) in try row.int(0) }
        #expect(whileLocked == 0)
        // A transaction cannot begin either.
        let blockedTransaction = await thrown { () async throws(SQLiteError) in
            try await writer.transaction { db throws(SQLiteError) in try db.execute("INSERT INTO t VALUES (2)") }
        }
        #expect(blockedTransaction?.isBusy == true)

        try await lock.release()
        try await writer.execute("INSERT INTO t VALUES (?)", [3])
        let values = try await writer.query("SELECT v FROM t") { row throws(SQLiteError) in try row.int(0) }
        #expect(values == [3])
    }

    @Test("result codes map to the right case, primary and extended")
    func codeMapping() {
        let message = "m"
        let table: [(Int32, SQLiteError)] = [
            (5, .busy(message: message)),
            (261, .busy(message: message)),          // SQLITE_BUSY_RECOVERY
            (517, .busy(message: message)),          // SQLITE_BUSY_SNAPSHOT
            (6, .locked(message: message)),
            (262, .locked(message: message)),        // SQLITE_LOCKED_SHAREDCACHE
            (8, .readOnly(message: message)),
            (1032, .readOnly(message: message)),     // SQLITE_READONLY_DBMOVED
            (19, .constraint(message: message, extendedCode: 19)),
            (2067, .constraint(message: message, extendedCode: 2067)),
            (1299, .constraint(message: message, extendedCode: 1299)),
            (11, .notADatabase(message: message)),   // SQLITE_CORRUPT
            (267, .notADatabase(message: message)),  // SQLITE_CORRUPT_VTAB
            (26, .notADatabase(message: message)),   // SQLITE_NOTADB
            (1, .step(code: 1, message: message)),
            (13, .step(code: 13, message: message)), // SQLITE_FULL
        ]
        for (code, expected) in table {
            #expect(SQLiteError(code: code & 0xFF, extendedCode: code, message: message) == expected, "code \(code)")
        }
        #expect(SQLiteError.busy(message: "x").resultCode == 5)
        #expect(SQLiteError.locked(message: "x").resultCode == 6)
        #expect(SQLiteError.constraint(message: "x", extendedCode: 2067).resultCode == 2067)
        #expect(SQLiteError.closed.resultCode == nil)
    }

    @Test("a file of garbage is .notADatabase at open")
    func garbageFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftSQLiteCorrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("garbage.sqlite")
        try CorruptFile.writeNotADatabase(at: path)
        let error = #expect(throws: SQLiteError.self) { try SQLiteDatabase(path: path) }
        #expect(error?.isNotADatabase == true)
    }

    @Test("a database truncated mid-page never reads as healthy")
    func truncatedDatabase() async throws {
        var configuration = SQLiteDatabase.Configuration()
        configuration.journal = .delete
        let holder = try TemporaryDatabase(configuration: configuration)
        try await holder.database.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, pad TEXT)")
        for index in 0..<400 {
            try await holder.database.execute("INSERT INTO t (pad) VALUES (?)", [String(repeating: "x", count: 200) + String(index)])
        }
        await holder.database.close()
        let size = try #require(try FileManager.default.attributesOfItem(atPath: holder.path.path)[.size] as? NSNumber).intValue
        try CorruptFile.truncate(at: holder.path, toLength: size / 2 + 123)
        // Either the open itself fails, or the file opens and the integrity check or a full scan reports the damage.
        let outcome = await thrown { () async throws(SQLiteError) -> Bool in
            let reopened = try holder.openAnother()
            let problems = try await reopened.integrityCheck()
            _ = try await reopened.query("SELECT pad FROM t")
            return problems.isEmpty
        }
        // It failed somewhere (the open, the integrity check, or the full scan), and as a database error, not a trap.
        let failure = try #require(outcome)
        #expect(failure.isNotADatabase || failure.isStep)
    }

    @Test("a step that fails after some rows throws and never returns the partial rows", arguments: StoreKind.allCases)
    func truncatedStep(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE n (v INTEGER)")
        // abs() of the smallest Int64 raises "integer overflow" when its row is reached: after two good rows.
        try await db.execute("INSERT INTO n VALUES (?), (?), (?), (?)", [1, 2, Int64.min, 4])
        // The statement itself is accepted and produces two rows before failing, as the control below shows.
        let good = try await db.query("SELECT abs(v) FROM n WHERE rowid <= 2 ORDER BY rowid") { row throws(SQLiteError) in try row.integer(0) }
        #expect(good == [1, 2])
        let failure = await thrown { () async throws(SQLiteError) in try await db.query("SELECT abs(v) FROM n ORDER BY rowid") }
        // An error and not a two-row array: the call returned nothing at all.
        let error = try #require(failure)
        guard case .step(_, let message) = error else { Issue.record("expected .step, got \(error)"); return }
        #expect(message.contains("overflow"))
        // The same through the mapping overload and `first`.
        await #expect(throws: SQLiteError.self) {
            try await db.query("SELECT abs(v) FROM n ORDER BY rowid") { row throws(SQLiteError) in try row.integer(0) }
        }
        // The connection is still usable: the failed statement was reset and finalized.
        let count = try await db.first("SELECT COUNT(*) FROM n") { row throws(SQLiteError) in try row.int(0) }
        #expect(count == 4)
    }

    @Test("a large blob round-trips intact", arguments: StoreKind.allCases)
    func largeBlob(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE b (data BLOB)")
        let size = 5 * 1024 * 1024
        var blob = [UInt8](repeating: 0, count: size)
        for index in 0..<size { blob[index] = UInt8(truncatingIfNeeded: index &* 31 &+ index >> 8) }
        try await db.execute("INSERT INTO b VALUES (?)", [blob])
        let length = try await db.first("SELECT length(data) FROM b") { row throws(SQLiteError) in try row.int(0) }
        #expect(length == size)
        let back = try #require(try await db.first("SELECT data FROM b") { row throws(SQLiteError) in try row.blob(0) })
        #expect(back.count == size)
        #expect(back == blob)
    }
}
