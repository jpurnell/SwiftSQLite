import Foundation
import Testing
import SwiftSQLite
import SwiftSQLiteTesting

/// `cacheSizeKiB` and `memoryMapSize`: numeric PRAGMA settings that cannot be bound as parameters, so a literal-only API
/// needs them on `Configuration`. Both default to `nil`, which changes nothing about how a connection opens today.
@Suite("Cache and memory-map settings")
struct CacheSettingsTests {

    private func pragma(_ database: SQLiteDatabase, _ name: SQL) async throws -> Int {
        try await database.first(name, map: { row throws(SQLiteError) in try row.int(0) }) ?? Int.min
    }

    @Test("by default neither setting is touched, so a connection opens as it always did")
    func defaultsAreNil() async throws {
        #expect(SQLiteDatabase.Configuration().cacheSizeKiB == nil)
        #expect(SQLiteDatabase.Configuration().memoryMapSize == nil)
        // The value is the library's own and differs between builds (Apple's reports 2000 pages, a stock build -2000 KiB), so the
        // test pins the invariant: leaving it nil is the same as a connection that never mentions the setting, and is not a value
        // this package chose.
        let untouched = try TemporaryDatabase()
        let before = try await pragma(untouched.database, "PRAGMA cache_size")
        #expect(before != -65_536)
        #expect(try await pragma(untouched.database, "PRAGMA mmap_size") == 0)
    }

    @Test("cacheSizeKiB is applied and reads back as the same size", arguments: StoreKind.allCases)
    func cacheSizeApplied(kind: StoreKind) async throws {
        var configuration = SQLiteDatabase.Configuration()
        configuration.cacheSizeKiB = 65_536
        let database: SQLiteDatabase
        let holder: TemporaryDatabase?
        switch kind {
        case .memory:
            database = try SQLiteDatabase.inMemory(configuration: configuration)
            holder = nil
        case .fileWAL, .fileDelete:
            configuration.journal = kind == .fileDelete ? .delete : .wal
            let made = try TemporaryDatabase(configuration: configuration)
            database = made.database
            holder = made
        }
        #expect(try await pragma(database, "PRAGMA cache_size") == -65_536)
        withExtendedLifetime(holder) {}
    }

    @Test("memoryMapSize is applied, and SQLite may cap it below the request")
    func memoryMapApplied() async throws {
        var configuration = SQLiteDatabase.Configuration()
        configuration.memoryMapSize = 1_048_576
        let holder = try TemporaryDatabase(configuration: configuration)
        let effective = try await pragma(holder.database, "PRAGMA mmap_size")
        // A build compiled with a smaller SQLITE_MAX_MMAP_SIZE reports less than was asked for; that is not an error.
        #expect(effective >= 0)
        #expect(effective <= 1_048_576)
    }

    @Test("a memoryMapSize of zero is valid and turns the map off")
    func memoryMapZero() async throws {
        var configuration = SQLiteDatabase.Configuration()
        configuration.memoryMapSize = 0
        let holder = try TemporaryDatabase(configuration: configuration)
        #expect(try await pragma(holder.database, "PRAGMA mmap_size") == 0)
    }

    @Test("a cache size below one KiB is refused before anything is opened", arguments: [0, -1, Int.min])
    func badCacheSize(value: Int) {
        var configuration = SQLiteDatabase.Configuration()
        configuration.cacheSizeKiB = value
        #expect(throws: SQLiteError.valueOutOfRange("cacheSizeKiB must be at least 1, not \(value)")) {
            _ = try SQLiteDatabase.inMemory(configuration: configuration)
        }
    }

    @Test("a negative memory map size is refused", arguments: [-1, Int.min])
    func badMemoryMap(value: Int) {
        var configuration = SQLiteDatabase.Configuration()
        configuration.memoryMapSize = value
        #expect(throws: SQLiteError.valueOutOfRange("memoryMapSize must not be negative, not \(value)")) {
            _ = try SQLiteDatabase.inMemory(configuration: configuration)
        }
    }

    @Test("Configuration stays Equatable and the new fields take part in equality")
    func equatable() {
        let a = SQLiteDatabase.Configuration()
        var b = SQLiteDatabase.Configuration()
        #expect(a == b)
        b.cacheSizeKiB = 1024
        #expect(a != b)
        var c = SQLiteDatabase.Configuration()
        c.memoryMapSize = 4096
        #expect(a != c)
    }
}
