import Foundation
import Testing
@testable import SwiftSQLite

/// The seam between the actor and whatever executes SQL. These tests drive `SQLiteDatabase` through a scripted engine that
/// contains no SQLite at all: if the actor still needed the C library, they would not compile, and if it made a call nobody
/// expected, they would fail. They are the proof that an engine other than the system SQLite can sit under the package.
@Suite("Engine seam")
struct EngineSeamTests {

    /// Everything the scripted engine saw, in order. Shared between the test and the engine, so it locks.
    // Justification: every access to calls, opens and closes goes through lock; a test reads it only to see what the engine was asked.
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var calls: [String] = []
        private var opens = 0
        private var closes = 0

        func record(_ call: String) { lock.withLock { calls.append(call) } }
        func opened() { lock.withLock { opens += 1 } }
        func closed() { lock.withLock { closes += 1 } }
        var sql: [String] { lock.withLock { calls } }
        var openCount: Int { lock.withLock { opens } }
        var closeCount: Int { lock.withLock { closes } }
    }

    struct ScriptedEngine: SQLiteEngine {
        let log: Log
        var versionNumber: Int32 = SQLiteVersion.minimumSupported
        /// Rows returned for a statement, by its text. Anything not listed returns no rows.
        var answers: [String: [[SQLiteValue]]] = [:]
        /// Set to make every statement whose text contains this fail.
        var failing: (match: String, error: SQLiteError)?
        /// Whether the connection reports a transaction still open when the actor asks.
        var inTransaction = true
        /// Makes `register` throw, as an engine without custom functions would.
        var refusesFunctions = false

        func open(_ target: SQLiteOpenTarget, access: SQLiteDatabase.Configuration.Access, busyTimeoutMilliseconds: Int32)
            throws(SQLiteError) -> any SQLiteConnection {
            log.opened()
            return ScriptedConnection(engine: self)
        }
    }

    final class ScriptedConnection: SQLiteConnection {
        let engine: ScriptedEngine
        init(engine: ScriptedEngine) { self.engine = engine }

        var isInTransaction: Bool { engine.inTransaction }

        private func note(_ sql: String) throws(SQLiteError) {
            engine.log.record(sql)
            if let failing = engine.failing, sql.contains(failing.match) { throw failing.error }
        }

        // The settings a freshly opened connection must read back: a private in-memory database, FULL, foreign keys on.
        private func rows(for sql: String) -> [[SQLiteValue]] {
            if let answer = engine.answers[sql] { return answer }
            switch sql {
            case "PRAGMA journal_mode": return [[.text("memory")]]
            case "PRAGMA synchronous": return [[.integer(2)]]
            case "PRAGMA foreign_keys": return [[.integer(1)]]
            default: return []
            }
        }

        func execute(_ sql: String, _ values: [SQLiteValue]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult {
            try note(sql)
            return SQLiteDatabase.ExecutionResult(changes: 1, lastInsertRowID: 42)
        }

        func forEachRow(_ sql: String, _ values: [SQLiteValue], _ body: (SQLiteRow) throws(SQLiteError) -> Void) throws(SQLiteError) {
            try note(sql)
            for values in rows(for: sql) { try body(SQLiteRow(columnNames: ["a"], values: values)) }
        }

        func script(_ sql: String) throws(SQLiteError) { try note(sql) }

        func executeBatch(_ sql: String, _ rows: [[SQLiteValue]]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult {
            try note(sql)
            return SQLiteDatabase.ExecutionResult(changes: rows.count, lastInsertRowID: 0)
        }

        func register(_ function: SQLiteFunction) throws(SQLiteError) {
            if engine.refusesFunctions {
                throw .step(code: SQLiteResultCode.error, message: "this engine does not support custom functions (\(function.name))")
            }
            engine.log.record("register \(function.name)/\(function.argumentCount)")
        }

        func close() { engine.log.closed() }
    }

    /// A function body for registration tests; the scripted engine never runs it.
    struct SeamAggregate: SQLiteAggregate {
        init() {}
        mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError) {}
        func finalize() throws(SQLiteError) -> SQLiteValue { .null }
    }

    private func database(_ engine: ScriptedEngine, configuration: SQLiteDatabase.Configuration = .init()) throws -> SQLiteDatabase {
        try SQLiteDatabase.inMemory(configuration: configuration, engine: engine)
    }

    @Test("validation trace: a query goes through the supplied engine and comes back as rows, with no SQLite")
    func queryThroughEngine() async throws {
        let log = Log()
        var engine = ScriptedEngine(log: log)
        engine.answers["SELECT a FROM t"] = [[.integer(1)]]
        let db = try database(engine)
        let values = try await db.query("SELECT a FROM t") { row throws(SQLiteError) in try row.int(0) }
        #expect(values == [1])
        #expect(log.openCount == 1)
    }

    @Test("execute reports the engine's changes and last row id unchanged")
    func executeResult() async throws {
        let db = try database(ScriptedEngine(log: Log()))
        let result = try await db.execute("INSERT INTO t VALUES (1)")
        #expect(result.changes == 1)
        #expect(result.lastInsertRowID == 42)
    }

    @Test("opening applies and reads back the connection settings as plain SQL")
    func openingSettings() throws {
        let log = Log()
        _ = try database(ScriptedEngine(log: log))
        let issued = log.sql
        #expect(issued.contains("PRAGMA synchronous = 2"))
        #expect(issued.contains("PRAGMA foreign_keys = 1"))
        #expect(issued.contains("PRAGMA synchronous"))
    }

    @Test("a cache size in the configuration reaches the engine as a PRAGMA")
    func cacheSizeReachesEngine() throws {
        let log = Log()
        var engine = ScriptedEngine(log: log)
        engine.answers["PRAGMA cache_size"] = [[.integer(-1024)]]
        var configuration = SQLiteDatabase.Configuration()
        configuration.cacheSizeKiB = 1024
        _ = try database(engine, configuration: configuration)
        #expect(log.sql.contains("PRAGMA cache_size = -1024"))
    }

    @Test("a function in the configuration is registered through the engine, after the settings, once each")
    func functionsReachEngine() throws {
        let log = Log()
        var configuration = SQLiteDatabase.Configuration()
        configuration.functions = [.aggregate("stdev", arguments: 1, SeamAggregate.self), .aggregate("other", arguments: 2, SeamAggregate.self)]
        _ = try database(ScriptedEngine(log: log), configuration: configuration)
        let issued = log.sql
        #expect(issued.filter { $0.hasPrefix("register ") } == ["register stdev/1", "register other/2"])
        let lastPragma = issued.lastIndex { $0.hasPrefix("PRAGMA") }
        let firstRegister = issued.firstIndex { $0.hasPrefix("register ") }
        #expect(try #require(lastPragma) < #require(firstRegister))
    }

    @Test("an engine that refuses custom functions fails the open, so they are never silently ignored")
    func engineRefusesFunctions() {
        var engine = ScriptedEngine(log: Log())
        engine.refusesFunctions = true
        var configuration = SQLiteDatabase.Configuration()
        configuration.functions = [.aggregate("stdev", arguments: 1, SeamAggregate.self)]
        #expect(throws: SQLiteError.step(code: 1, message: "this engine does not support custom functions (stdev)")) {
            _ = try SQLiteDatabase.inMemory(configuration: configuration, engine: engine)
        }
    }

    @Test("an engine below the version floor is refused before it is asked to open anything")
    func versionFloor() {
        let log = Log()
        var engine = ScriptedEngine(log: log)
        engine.versionNumber = SQLiteVersion.minimumSupported - 1
        #expect(throws: SQLiteError.versionTooOld(found: engine.versionNumber, required: SQLiteVersion.minimumSupported)) {
            _ = try SQLiteDatabase.inMemory(engine: engine)
        }
        #expect(log.openCount == 0)
    }

    @Test("a transaction issues BEGIN IMMEDIATE then COMMIT, in that order")
    func commitOrder() async throws {
        let log = Log()
        let db = try database(ScriptedEngine(log: log))
        let before = log.sql.count
        try await db.transaction { database throws(SQLiteError) in
            _ = try database.execute("INSERT INTO t VALUES (1)")
        }
        #expect(Array(log.sql.dropFirst(before)) == ["BEGIN IMMEDIATE", "INSERT INTO t VALUES (1)", "COMMIT"])
    }

    @Test("a batch outside a transaction is wrapped in BEGIN IMMEDIATE and COMMIT, and reaches the engine once")
    func batchWrapped() async throws {
        let log = Log()
        let db = try database(ScriptedEngine(log: log))
        let before = log.sql.count
        let result = try await db.executeBatch("INSERT INTO t VALUES (?)", [[1], [2], [3]])
        #expect(result.changes == 3)
        #expect(Array(log.sql.dropFirst(before)) == ["BEGIN IMMEDIATE", "INSERT INTO t VALUES (?)", "COMMIT"])
    }

    @Test("a batch inside a transaction adds no BEGIN or COMMIT of its own")
    func batchJoins() async throws {
        let log = Log()
        let db = try database(ScriptedEngine(log: log))
        let before = log.sql.count
        try await db.transaction { database throws(SQLiteError) in
            _ = try database.executeBatch("INSERT INTO t VALUES (?)", [[1]])
        }
        #expect(Array(log.sql.dropFirst(before)) == ["BEGIN IMMEDIATE", "INSERT INTO t VALUES (?)", "COMMIT"])
    }

    @Test("an empty batch does not touch the engine")
    func emptyBatchSkipsEngine() async throws {
        let log = Log()
        let db = try database(ScriptedEngine(log: log))
        let before = log.sql.count
        _ = try await db.executeBatch("INSERT INTO t VALUES (?)", [])
        #expect(log.sql.count == before)
    }

    @Test("a failed body rolls back while the engine reports the transaction open")
    func rollbackWhenOpen() async throws {
        let log = Log()
        let db = try database(ScriptedEngine(log: log, inTransaction: true))
        await #expect(throws: SQLiteError.valueOutOfRange("boom")) {
            try await db.transaction { _ throws(SQLiteError) in throw SQLiteError.valueOutOfRange("boom") }
        }
        #expect(log.sql.last == "ROLLBACK")
    }

    @Test("a failed body does not roll back a transaction the engine has already ended")
    func noRollbackWhenEnded() async throws {
        let log = Log()
        let db = try database(ScriptedEngine(log: log, inTransaction: false))
        await #expect(throws: SQLiteError.valueOutOfRange("boom")) {
            try await db.transaction { _ throws(SQLiteError) in throw SQLiteError.valueOutOfRange("boom") }
        }
        #expect(!log.sql.contains("ROLLBACK"))
    }

    @Test("an engine's error reaches the caller as it was thrown")
    func errorPassesThrough() async throws {
        let log = Log()
        var engine = ScriptedEngine(log: log)
        engine.failing = ("INSERT", .busy(message: "locked by another process"))
        let db = try database(engine)
        await #expect(throws: SQLiteError.busy(message: "locked by another process")) {
            try await db.execute("INSERT INTO t VALUES (1)")
        }
    }

    @Test("close reaches the engine once, and a closed database refuses further work")
    func closing() async throws {
        let log = Log()
        let db = try database(ScriptedEngine(log: log))
        await db.close()
        await db.close()
        #expect(log.closeCount == 1)
        await #expect(throws: SQLiteError.closed) { try await db.execute("SELECT 1") }
    }
}
