import Foundation
import Testing
@testable import SwiftSQLite
import SwiftSQLiteTesting

/// `umask` is process-wide, so every test here runs one at a time and restores it.
@Suite("File permissions", .serialized)
struct PermissionTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftSQLitePerm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func mode(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let permissions = attributes[.posixPermissions] as? NSNumber else { return -1 }
        return permissions.intValue
    }

    @Test("a new database and its -wal and -shm are 0600 even under umask 0")
    func newFileOwnerOnly() async throws {
        let directory = try scratch()
        let previous = umask(0)
        defer { umask(previous); try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("db.sqlite")
        let db = try SQLiteDatabase(path: path)
        try await db.execute("CREATE TABLE t (v)")
        try await db.execute("INSERT INTO t VALUES (1)")
        #expect(try mode(path) == 0o600)
        let wal = URL(fileURLWithPath: path.path + "-wal")
        let shm = URL(fileURLWithPath: path.path + "-shm")
        #expect(FileManager.default.fileExists(atPath: wal.path))
        #expect(FileManager.default.fileExists(atPath: shm.path))
        #expect(try mode(wal) == 0o600)
        #expect(try mode(shm) == 0o600)
    }

    @Test("the file exists with mode 0600 before SQLite opens it")
    func createdBeforeOpen() throws {
        let directory = try scratch()
        let previous = umask(0)
        defer { umask(previous); try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("pre.sqlite")
        let existed = try FilePermissions.prepareFile(at: path, mode: 0o600)
        #expect(!existed)
        #expect(try mode(path) == 0o600)
        #expect(try FileManager.default.attributesOfItem(atPath: path.path)[.size] as? NSNumber == 0)
        let again = try FilePermissions.prepareFile(at: path, mode: 0o600)
        #expect(again)
    }

    @Test("an existing 0644 file is tightened to 0600")
    func tightensExisting() async throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("old.sqlite")
        try Data().write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path.path)
        let db = try SQLiteDatabase(path: path)
        try await db.execute("CREATE TABLE t (v)")
        #expect(try mode(path) == 0o600)
    }

    @Test("a configured mode other than 0600 is honoured")
    func customMode() async throws {
        let directory = try scratch()
        let previous = umask(0)
        defer { umask(previous); try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("group.sqlite")
        var configuration = SQLiteDatabase.Configuration()
        configuration.fileMode = 0o640
        let db = try SQLiteDatabase(path: path, configuration: configuration)
        try await db.execute("CREATE TABLE t (v)")
        #expect(try mode(path) == 0o640)
    }

    @Test("fileMode nil leaves the mode to the umask, as a documented opt-out")
    func umaskOptOut() async throws {
        let directory = try scratch()
        let previous = umask(0o022)
        defer { umask(previous); try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("umask.sqlite")
        var configuration = SQLiteDatabase.Configuration()
        configuration.fileMode = nil
        let db = try SQLiteDatabase(path: path, configuration: configuration)
        try await db.execute("CREATE TABLE t (v)")
        #expect(try mode(path) == 0o644)
    }

    @Test("missing parent directories are created 0700; an existing parent is left alone")
    func parentDirectories() async throws {
        let directory = try scratch()
        let previous = umask(0)
        defer { umask(previous); try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        let nested = directory.appendingPathComponent("a", isDirectory: true).appendingPathComponent("b", isDirectory: true)
        let path = nested.appendingPathComponent("db.sqlite")
        let db = try SQLiteDatabase(path: path)
        try await db.execute("CREATE TABLE t (v)")
        #expect(try mode(nested) == 0o700)
        #expect(try mode(nested.deletingLastPathComponent()) == 0o700)
        #expect(try mode(directory) == 0o755)
    }

    @Test("with parent creation off, a missing parent is an error and nothing is created")
    func parentCreationOff() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let nested = directory.appendingPathComponent("missing", isDirectory: true)
        var configuration = SQLiteDatabase.Configuration()
        configuration.createParentDirectories = false
        #expect(throws: SQLiteError.self) { try SQLiteDatabase(path: nested.appendingPathComponent("db.sqlite"), configuration: configuration) }
        #expect(!FileManager.default.fileExists(atPath: nested.path))
    }

    @Test("an unwritable file opened with the opt-out reports a read-only error")
    func unwritableFile() async throws {
        let directory = try scratch()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: directory.appendingPathComponent("ro.sqlite").path)
            try? FileManager.default.removeItem(at: directory)
        }
        let path = directory.appendingPathComponent("ro.sqlite")
        var writable = SQLiteDatabase.Configuration()
        writable.journal = .delete
        let seed = try SQLiteDatabase(path: path, configuration: writable)
        try await seed.execute("CREATE TABLE t (v)")
        await seed.close()
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: path.path)
        var configuration = SQLiteDatabase.Configuration()
        configuration.fileMode = nil
        configuration.journal = .unchanged
        let db = try SQLiteDatabase(path: path, configuration: configuration)
        let rejected = await thrown { () async throws(SQLiteError) in try await db.execute("INSERT INTO t VALUES (1)") }
        #expect(rejected?.isReadOnly == true)
    }
}
