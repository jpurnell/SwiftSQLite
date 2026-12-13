import Foundation
import Testing
import SwiftSQLite  // public API only: a consumer's view of the on-disk contract

/// The on-disk contract of 1.0.0 (see "Stability" in the DocC catalog). SwiftSQLite has no file format of its own: the
/// file is a SQLite 3 database. What is frozen is how `PRAGMA user_version` is used, and the settings a new file gets.
///
/// The two fixtures in `Fixtures/` were written by the 0.2.1 release (the tag, extracted and built in a scratch package),
/// two migrations applied and two rows inserted, with the connection closed so that each is one file (no `-wal`).
/// `v0_2_1_notes_v2.sqlite` is stamped 2; `v0_2_1_notes_future_v99.sqlite` is the same file stamped 99. They are never
/// opened in place: each test works on a copy.
@Suite("Format pins: files written by 0.2.1 still open, and the stamp keeps its meaning")
struct FormatPinTests {

    static let notes1 = SQLiteMigration(version: 1, name: "notes", steps: [
        "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)",
    ])
    static let notes2 = SQLiteMigration(version: 2, name: "notes.at", steps: [
        "ALTER TABLE notes ADD COLUMN at INTEGER NOT NULL DEFAULT 0",
        "CREATE INDEX notes_at ON notes (at)",
    ])
    static let notes3 = SQLiteMigration(version: 3, name: "tags", steps: [
        "CREATE TABLE tags (note INTEGER NOT NULL REFERENCES notes (id), tag TEXT NOT NULL)",
    ])

    private static var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures", isDirectory: true)
    }

    /// A private copy of a fixture in its own directory, so a test cannot change the committed bytes.
    private static func copy(of name: String) throws -> (file: URL, directory: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FormatPin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent(name), to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return (file, directory)
    }

    // MARK: the fixtures themselves, read by the raw C API (no code shared with the package)

    @Test("the fixtures are what the notes say: one file each, WAL, stamps 2 and 99, one table, two rows",
          arguments: [("v0_2_1_notes_v2.sqlite", "2"), ("v0_2_1_notes_future_v99.sqlite", "99")])
    func fixtureIsAsDescribed(name: String, stamp: String) throws {
        let (file, directory) = try Self.copy(of: name)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = try Data(contentsOf: file)
        #expect(bytes.prefix(16) == Data("SQLite format 3\0".utf8))
        #expect(bytes[18] == 2 && bytes[19] == 2, "file format version bytes 2 mean WAL")
        #expect(try RawSQLite.firstValue(file, "PRAGMA user_version") == stamp)
        #expect(try RawSQLite.firstValue(file, "SELECT group_concat(name) FROM sqlite_master WHERE type = 'table' ORDER BY name") == "notes")
        #expect(try RawSQLite.firstValue(file, "SELECT count(*) FROM notes") == "2")
    }

    // MARK: a 0.2.1 file opens, and migrating it is a no-op or a step forward

    @Test("a file written by 0.2.1 opens, applies nothing, and keeps its rows")
    func opensAndAppliesNothing() async throws {
        let (file, directory) = try Self.copy(of: "v0_2_1_notes_v2.sqlite")
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try SQLiteDatabase(path: file)
        #expect(try await db.migrate([Self.notes1, Self.notes2]) == [])
        #expect(try await db.userVersion() == 2)
        #expect(try await db.journalMode() == "wal")
        #expect(try await db.columnNames(table: "notes") == ["id", "body", "at"])
        let rows = try await db.query("SELECT id, body, at FROM notes ORDER BY id") { row throws(SQLiteError) in
            (try row.int(0), try row.text(1), try row.integer(2))
        }
        #expect(rows.map(\.0) == [1, 2])
        #expect(rows.map(\.1) == ["first", "second"])
        #expect(rows.map(\.2) == [1_700_000_000_000, 1_700_000_000_001])
        #expect(try await db.integrityCheck() == [])
    }

    @Test("a newer release's migration 3 applies on top of a 0.2.1 file, and the stamp follows to 3")
    func stepsForward() async throws {
        let (file, directory) = try Self.copy(of: "v0_2_1_notes_v2.sqlite")
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try SQLiteDatabase(path: file)
        #expect(try await db.migrate([Self.notes1, Self.notes2, Self.notes3]) == [3])
        #expect(try await db.userVersion() == 3)
        #expect(try await db.tableNames() == ["notes", "tags"])
    }

    // MARK: a file stamped newer than the code is refused and left alone

    @Test("a file stamped 99 is refused with schemaTooNew, and the file's bytes are unchanged")
    func schemaTooNewLeavesTheFileUnchanged() async throws {
        let (file, directory) = try Self.copy(of: "v0_2_1_notes_future_v99.sqlite")
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try Data(contentsOf: file)
        let db = try SQLiteDatabase(path: file)
        let error = await thrown { () async throws(SQLiteError) in try await db.migrate([Self.notes1, Self.notes2]) }
        #expect(error == .schemaTooNew(stored: 99, supported: 2))
        #expect(try await db.userVersion() == 99)
        await db.close()
        #expect(try Data(contentsOf: file) == before)
    }

    // MARK: a new file gets the documented defaults

    @Test("a new database gets WAL, synchronous FULL, foreign keys on, a 5 s busy timeout, file mode 0600 and directories 0700")
    func defaultsOfANewFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FormatPin-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a", isDirectory: true).appendingPathComponent("new.sqlite")
        let db = try SQLiteDatabase(path: file)
        #expect(try await db.journalMode() == "wal")
        #expect(try await db.first("PRAGMA synchronous") { row throws(SQLiteError) in try row.int(0) } == 2)
        #expect(try await db.first("PRAGMA foreign_keys") { row throws(SQLiteError) in try row.int(0) } == 1)
        #expect(try await db.first("PRAGMA busy_timeout") { row throws(SQLiteError) in try row.int(0) } == 5000)
        #expect(try await db.userVersion() == 0, "a new file is unstamped until a migration runs")
        func mode(_ url: URL) throws -> Int {
            (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1
        }
        #expect(try mode(file) == 0o600)
        #expect(try mode(file.deletingLastPathComponent()) == 0o700)
        let configuration = SQLiteDatabase.Configuration()
        #expect(configuration.journal == .wal && configuration.synchronous == .full)
        #expect(configuration.foreignKeys && configuration.createParentDirectories)
        #expect(configuration.fileMode == 0o600 && configuration.directoryMode == 0o700)
        #expect(configuration.access == .readWrite && configuration.busyTimeout == .seconds(5))
    }

    @Test("a stamp is the highest migration applied: 1, then 2, then 3, with no gaps")
    func stampIsTheHighestApplied() async throws {
        let db = try SQLiteDatabase.inMemory()
        for (upTo, expected) in [(1, [1]), (2, [2]), (3, [3])] {
            let applied = try await db.migrate([Self.notes1, Self.notes2, Self.notes3].filter { $0.version <= upTo })
            #expect(applied == expected)
            #expect(try await db.userVersion() == upTo)
        }
    }
}
