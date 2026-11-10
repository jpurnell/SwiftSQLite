import Foundation
import Testing
@testable import SwiftSQLite
import SwiftSQLiteTesting

private let notes1 = SQLiteMigration(version: 1, name: "notes", steps: [
    "CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)",
])
private let notes2 = SQLiteMigration(version: 2, name: "notes.at", steps: [
    "ALTER TABLE notes ADD COLUMN at INTEGER NOT NULL DEFAULT 0",
    "CREATE INDEX notes_at ON notes (at)",
])
private let notes3 = SQLiteMigration(version: 3, name: "tags", steps: [
    "CREATE TABLE tags (note INTEGER NOT NULL REFERENCES notes (id), tag TEXT NOT NULL)",
])

@Suite("Migrations")
struct MigrationTests {
    @Test("a fresh file runs 1 through N and stamps N", arguments: StoreKind.allCases)
    func fresh(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        let applied = try await db.migrate([notes1, notes2, notes3])
        #expect(applied == [1, 2, 3])
        #expect(try await db.userVersion() == 3)
        #expect(try await db.tableNames() == ["notes", "tags"])
        #expect(try await db.columnNames(table: "notes") == ["id", "body", "at"])
    }

    @Test("a file at version k runs only k+1 through N, and its data survives", arguments: StoreKind.allCases)
    func resumes(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.migrate([notes1, notes2, notes3], upTo: 1)
        #expect(try await db.userVersion() == 1)
        try await db.execute("INSERT INTO notes (body) VALUES (?)", ["old row"])
        let applied = try await db.migrate([notes1, notes2, notes3])
        #expect(applied == [2, 3])
        #expect(try await db.userVersion() == 3)
        let rows = try await db.query("SELECT body, at FROM notes") { row throws(SQLiteError) in (try row.text(0), try row.int(1)) }
        #expect(rows.count == 1)
        #expect(rows.first?.0 == "old row")
        #expect(rows.first?.1 == 0)
    }

    @Test("a current file applies nothing", arguments: StoreKind.allCases)
    func alreadyCurrent(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.migrate([notes1, notes2])
        #expect(try await db.migrate([notes1, notes2]) == [])
        #expect(try await db.userVersion() == 2)
    }

    @Test("an unversioned file with the legacy schema adopts migration 1 as a no-op", arguments: StoreKind.allCases)
    func adoptsLegacy(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        // What a deployed store looks like today: the tables exist, user_version is 0, and there is data.
        try await db.executeScript("CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)")
        try await db.execute("INSERT INTO notes (body) VALUES (?)", ["deployed"])
        #expect(try await db.userVersion() == 0)
        let applied = try await db.migrate([notes1])
        #expect(applied == [1])
        #expect(try await db.userVersion() == 1)
        let bodies = try await db.query("SELECT body FROM notes") { row throws(SQLiteError) in try row.text(0) }
        #expect(bodies == ["deployed"])
    }

    @Test("a file written through the raw C API is adopted and then migrated")
    func adoptsFileFromRawAPI() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftSQLiteLegacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("legacy.sqlite")
        try RawSQLite.run(file, "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL); INSERT INTO notes (body) VALUES ('from the raw API');")
        #expect(try RawSQLite.firstValue(file, "PRAGMA user_version") == "0")
        let db = try SQLiteDatabase(path: file)
        #expect(try await db.migrate([notes1, notes2]) == [1, 2])
        await db.close()
        // The independent reader agrees with what the package reports.
        #expect(try RawSQLite.firstValue(file, "PRAGMA user_version") == "2")
        #expect(try RawSQLite.firstValue(file, "SELECT body || '/' || at FROM notes") == "from the raw API/0")
    }

    @Test("a failing migration rolls back its change and its stamp", arguments: StoreKind.allCases)
    func failureRollsBack(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        let broken = SQLiteMigration(version: 2, name: "broken", steps: [
            "CREATE TABLE half_done (a)",
            "INSERT INTO no_such_table VALUES (1)",
        ])
        let error = await thrown { () async throws(SQLiteError) in try await db.migrate([notes1, broken]) }
        guard case .migrationFailed(let version, _)? = error else {
            Issue.record("expected .migrationFailed, got \(String(describing: error))")
            return
        }
        #expect(version == 2)
        // Migration 1 committed on its own; migration 2 left nothing behind.
        #expect(try await db.userVersion() == 1)
        #expect(try await db.tableNames() == ["notes"])
    }

    @Test("a data-rewrite migration runs in the migration's transaction", arguments: StoreKind.allCases)
    func dataRewrite(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.migrate([notes1])
        try await db.execute("INSERT INTO notes (body) VALUES (?), (?)", ["alpha", "beta"])
        let rewrite = SQLiteMigration(version: 2, name: "uppercase bodies") { db throws(SQLiteError) in
            let rows = try db.query("SELECT id, body FROM notes ORDER BY id")
            for row in rows {
                try db.execute("UPDATE notes SET body = ? WHERE id = ?", [try row.text("body").uppercased(), try row.integer("id")])
            }
        }
        #expect(try await db.migrate([notes1, rewrite]) == [2])
        let bodies = try await db.query("SELECT body FROM notes ORDER BY id") { row throws(SQLiteError) in try row.text(0) }
        #expect(bodies == ["ALPHA", "BETA"])
    }

    @Test("a data-rewrite migration that fails part-way leaves the data and the version untouched", arguments: StoreKind.allCases)
    func dataRewriteRollsBack(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.migrate([notes1])
        try await db.execute("INSERT INTO notes (body) VALUES (?), (?)", ["alpha", "beta"])
        let failing = SQLiteMigration(version: 2, name: "fails after one write") { db throws(SQLiteError) in
            try db.execute("UPDATE notes SET body = ? WHERE id = ?", ["CHANGED", 1])
            throw SQLiteError.valueOutOfRange("planned failure")
        }
        let error = await thrown { () async throws(SQLiteError) in try await db.migrate([notes1, failing]) }
        #expect(error == .migrationFailed(version: 2, message: "value out of range: planned failure"))
        let bodies = try await db.query("SELECT body FROM notes ORDER BY id") { row throws(SQLiteError) in try row.text(0) }
        #expect(bodies == ["alpha", "beta"])
        #expect(try await db.userVersion() == 1)
    }

    @Test("a file newer than the newest migration is refused and left unchanged", arguments: StoreKind.allCases)
    func schemaTooNew(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.migrate([notes1, notes2, notes3])
        let error = await thrown { () async throws(SQLiteError) in try await db.migrate([notes1, notes2]) }
        #expect(error == .schemaTooNew(stored: 3, supported: 2))
        #expect(try await db.userVersion() == 3)
        #expect(try await db.tableNames() == ["notes", "tags"])
    }

    @Test("a file stamped through the raw C API at a newer version is refused")
    func schemaTooNewFromRawAPI() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftSQLiteNew-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("future.sqlite")
        try RawSQLite.run(file, "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL); PRAGMA user_version = 9;")
        let db = try SQLiteDatabase(path: file)
        let error = await thrown { () async throws(SQLiteError) in try await db.migrate([notes1]) }
        #expect(error == .schemaTooNew(stored: 9, supported: 1))
        await db.close()
        #expect(try RawSQLite.firstValue(file, "PRAGMA user_version") == "9")
    }

    @Test("invalid lists are refused before anything changes")
    func invalidLists() async throws {
        let db = try SQLiteDatabase.inMemory()
        func step(_ version: Int) -> SQLiteMigration {
            SQLiteMigration(version: version, name: "v\(version)", steps: ["CREATE TABLE IF NOT EXISTS t (a)"])
        }
        let lists: [[SQLiteMigration]] = [[step(2)], [step(1), step(3)], [step(1), step(1)], [step(0)], [step(-1), step(1)]]
        for list in lists {
            let error = await thrown { () async throws(SQLiteError) in try await db.migrate(list) }
            guard case .invalidMigrations? = error else {
                Issue.record("expected .invalidMigrations for versions \(list.map(\.version)), got \(String(describing: error))")
                continue
            }
        }
        #expect(try await db.userVersion() == 0)
        #expect(try await db.tableNames() == [])
    }

    @Test("an unsorted list is applied in version order")
    func unsorted() async throws {
        let db = try SQLiteDatabase.inMemory()
        #expect(try await db.migrate([notes2, notes1]) == [1, 2])
    }

    @Test("an empty list on a fresh file does nothing")
    func empty() async throws {
        let db = try SQLiteDatabase.inMemory()
        #expect(try await db.migrate([]) == [])
        #expect(try await db.userVersion() == 0)
    }

    @Test("migrating inside a transaction is refused")
    func notInsideTransaction() async throws {
        let db = try SQLiteDatabase.inMemory()
        let error = await thrown { () async throws(SQLiteError) in
            try await db.transaction { db throws(SQLiteError) in _ = try db.migrate([notes1]) }
        }
        #expect(error == .nestedTransaction)
        #expect(try await db.userVersion() == 0)
    }

    @Test("the testing helper's upTo builds an older file")
    func upTo() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await db.migrate([notes1, notes2, notes3], upTo: 2)
        #expect(try await db.userVersion() == 2)
        #expect(try await db.tableNames() == ["notes"])
    }
}
