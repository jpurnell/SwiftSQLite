import Foundation
import Testing
import SwiftSQLite
import SwiftSQLiteTesting

/// `backup(to:)`: a consistent, owner-only copy made while the database is in use. `umask` is process-wide, so these run one at a time.
@Suite("Backup", .serialized)
struct BackupTests {
    private func mode(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    private func seed(_ database: SQLiteDatabase) async throws {
        try await database.executeScript("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT NOT NULL)")
        try await database.execute("INSERT INTO t (v) VALUES (?)", ["one"])
        try await database.execute("INSERT INTO t (v) VALUES (?)", ["two"])
    }

    @Test("the copy holds the same rows, passes the integrity check, and opens read-only")
    func copiesTheRows() async throws {
        let holder = try TemporaryDatabase()
        try await seed(holder.database)
        let destination = holder.directory.appendingPathComponent("backups/copy.sqlite")
        try await holder.database.backup(to: destination)
        var configuration = SQLiteDatabase.Configuration()
        configuration.access = .readOnly
        let copy = try SQLiteDatabase(path: destination, configuration: configuration)
        let values = try await copy.query("SELECT v FROM t ORDER BY id") { row throws(SQLiteError) in try row.text(0) }
        #expect(values == ["one", "two"])
        #expect(try await copy.integrityCheck().isEmpty)
    }

    @Test("the copy is 0600 and a directory the call creates is 0700, even under umask 0")
    func ownerOnly() async throws {
        let holder = try TemporaryDatabase()
        try await seed(holder.database)
        let previous = umask(0)
        defer { umask(previous) }
        let destination = holder.directory.appendingPathComponent("new/inner/copy.sqlite")
        try await holder.database.backup(to: destination)
        #expect(try mode(destination) == 0o600)
        #expect(try mode(destination.deletingLastPathComponent()) == 0o700)
        #expect(try mode(destination.deletingLastPathComponent().deletingLastPathComponent()) == 0o700)
    }

    @Test("an existing destination is refused and left exactly as it was")
    func refusesToOverwrite() async throws {
        let holder = try TemporaryDatabase()
        try await seed(holder.database)
        let destination = holder.directory.appendingPathComponent("copy.sqlite")
        try Data("keep me".utf8).write(to: destination)
        let failure = try #require(await thrown { () async throws(SQLiteError) in try await holder.database.backup(to: destination) })
        #expect(failure.isCannotOpen)
        #expect(try Data(contentsOf: destination) == Data("keep me".utf8))
    }

    @Test("a destination that cannot be created throws and leaves nothing behind")
    func failureLeavesNothing() async throws {
        let holder = try TemporaryDatabase()
        try await seed(holder.database)
        let blocker = holder.directory.appendingPathComponent("blocker")
        try Data("a file, not a directory".utf8).write(to: blocker)
        let destination = blocker.appendingPathComponent("copy.sqlite")
        let failure = try #require(await thrown { () async throws(SQLiteError) in try await holder.database.backup(to: destination) })
        if case .permissions = failure {} else { Issue.record("expected a permissions error, got \(failure)") }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: holder.directory.path).filter { $0.hasPrefix(".backup-") }
        #expect(leftovers.isEmpty)
    }

    @Test("a copy taken while another connection writes is a committed state, never half of a transaction")
    func consistentWhileWriting() async throws {
        let holder = try TemporaryDatabase()
        try await holder.database.executeScript("CREATE TABLE pairs (id INTEGER PRIMARY KEY, v INTEGER NOT NULL)")
        let writer = try holder.openAnother()
        let task = Task {
            for round in 0..<300 {
                try? await writer.transaction { database throws(SQLiteError) in
                    try database.execute("INSERT INTO pairs (v) VALUES (?)", [round])
                    try database.execute("INSERT INTO pairs (v) VALUES (?)", [round])
                }
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        let destination = holder.directory.appendingPathComponent("mid-write.sqlite")
        try await holder.database.backup(to: destination)
        await task.value
        let copy = try SQLiteDatabase(path: destination)
        let count = try await copy.first("SELECT COUNT(*) FROM pairs") { row throws(SQLiteError) in try row.int(0) }
        let total = try #require(count)
        #expect(total % 2 == 0)
        #expect(try await copy.integrityCheck().isEmpty)
    }

    @Test("the source is unchanged by a backup and still writable")
    func sourceUnaffected() async throws {
        let holder = try TemporaryDatabase()
        try await seed(holder.database)
        try await holder.database.backup(to: holder.directory.appendingPathComponent("copy.sqlite"))
        try await holder.database.execute("INSERT INTO t (v) VALUES (?)", ["three"])
        let count = try await holder.database.first("SELECT COUNT(*) FROM t") { row throws(SQLiteError) in try row.int(0) }
        #expect(count == 3)
    }
}
