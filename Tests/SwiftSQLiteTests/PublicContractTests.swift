import Foundation
import Testing
import SwiftSQLite  // public API only, on purpose: no @testable. An `internal` symbol cannot be what makes a test here pass.

/// The 1.0.0 promises that are about the shape of the public enums, written the way an outside package would write
/// them. `project/api/` pins the declarations; these pin what a consumer's `switch` relies on. See "Stability" in the
/// DocC catalog.
@Suite("Public contract: the closed enums, the open input enums and the one-requirement protocol")
struct PublicContractTests {

    // MARK: SQLiteError is closed

    /// A consumer's mapping of every error, as SwiftDiagnosticsHub writes it: an exhaustive `switch` with NO `default`
    /// and no `@unknown default`. Deleting any one `case` line below makes this file stop compiling, which is the
    /// point: a new `SQLiteError` case is a major release because it would do the same to every such consumer.
    static func name(of error: SQLiteError) -> String {
        switch error {
        case .cannotOpen: "cannotOpen"
        case .permissions: "permissions"
        case .busy: "busy"
        case .locked: "locked"
        case .readOnly: "readOnly"
        case .constraint: "constraint"
        case .notADatabase: "notADatabase"
        case .prepare: "prepare"
        case .bind: "bind"
        case .step: "step"
        case .typeMismatch: "typeMismatch"
        case .noSuchColumn: "noSuchColumn"
        case .valueOutOfRange: "valueOutOfRange"
        case .schemaTooNew: "schemaTooNew"
        case .migrationFailed: "migrationFailed"
        case .invalidMigrations: "invalidMigrations"
        case .invalidIdentifier: "invalidIdentifier"
        case .versionTooOld: "versionTooOld"
        case .nestedTransaction: "nestedTransaction"
        case .closed: "closed"
        }
    }

    static let everyError: [SQLiteError] = [
        .cannotOpen(path: "p", code: 14, message: "m"), .permissions(path: "p", message: "m"), .busy(message: "m"),
        .locked(message: "m"), .readOnly(message: "m"), .constraint(message: "m", extendedCode: 2067),
        .notADatabase(message: "m"), .prepare(message: "m"), .bind(index: 1, message: "m"), .step(code: 1, message: "m"),
        .typeMismatch(column: 0, expected: "integer"), .noSuchColumn("c"), .valueOutOfRange("v"),
        .schemaTooNew(stored: 9, supported: 2), .migrationFailed(version: 1, message: "m"), .invalidMigrations("m"),
        .invalidIdentifier("1x"), .versionTooOld(found: 1, required: 2), .nestedTransaction, .closed,
    ]

    @Test("SQLiteError has exactly 20 cases, each named, and a consumer's switch needs no default")
    func errorIsClosed() {
        let names = Self.everyError.map(Self.name(of:))
        #expect(names.count == 20)
        #expect(Set(names).count == 20)
    }

    @Test("every error describes itself and carries no more than the message it was given")
    func errorsDescribe() {
        for error in Self.everyError { #expect(!error.description.isEmpty) }
        #expect(SQLiteError.invalidIdentifier("1x").description == "invalid identifier: 1x")
    }

    // MARK: SQLiteValue is closed

    @Test("SQLiteValue has the five SQLite storage classes and a switch needs no default")
    func valueIsClosed() {
        func storageClass(_ value: SQLiteValue) -> String {
            switch value {
            case .integer: "integer"
            case .real: "real"
            case .text: "text"
            case .blob: "blob"
            case .null: "null"
            }
        }
        let all: [SQLiteValue] = [.integer(1), .real(1.5), .text("a"), .blob([1]), .null]
        #expect(all.map(storageClass) == ["integer", "real", "text", "blob", "null"])
    }

    // MARK: the input enums may grow in a minor release

    /// A consumer's switch over the three `Configuration` enums, written as the Stability article advises: it ends in
    /// `@unknown default`, because a minor release may add a case (decision D3).
    @Test("the Configuration enums are read with `@unknown default`, and name every case today")
    func inputEnumsAreOpen() {
        func access(_ value: SQLiteDatabase.Configuration.Access) -> String {
            switch value {
            case .readWrite: "readWrite"
            case .readOnly: "readOnly"
            @unknown default: "unknown"
            }
        }
        func journal(_ value: SQLiteDatabase.Configuration.Journal) -> String {
            switch value {
            case .wal: "wal"
            case .delete: "delete"
            case .unchanged: "unchanged"
            @unknown default: "unknown"
            }
        }
        func synchronous(_ value: SQLiteDatabase.Configuration.Synchronous) -> String {
            switch value {
            case .full: "full"
            case .normal: "normal"
            @unknown default: "unknown"
            }
        }
        #expect([access(.readWrite), access(.readOnly)] == ["readWrite", "readOnly"])
        #expect([journal(.wal), journal(.delete), journal(.unchanged)] == ["wal", "delete", "unchanged"])
        #expect([synchronous(.full), synchronous(.normal)] == ["full", "normal"])
    }

    // MARK: SQLiteBindable has one requirement

    /// A conformer outside the package, with only the one requirement. If a second requirement were added, this would
    /// stop compiling: that is a major release.
    struct Celsius: SQLiteBindable {
        var degrees: Double
        func sqliteValue() throws(SQLiteError) -> SQLiteValue { .real(degrees) }
    }

    @Test("a type outside the package conforms to SQLiteBindable with one method and binds through the public API")
    func outsideConformer() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await db.execute("CREATE TABLE readings (c REAL NOT NULL)")
        try await db.execute("INSERT INTO readings (c) VALUES (?)", [Celsius(degrees: 21.5)])
        let value = try await db.first("SELECT c FROM readings") { row throws(SQLiteError) in try row.real(0) }
        #expect(value?.isEqual(to: 21.5) == true)
    }

    // MARK: what stays public on purpose

    @Test("the SQLite version API is public: floor, linked version, dotted form and the check")
    func versionAPIIsPublic() throws {
        #expect(SQLiteVersion.minimumSupported == 3_043_000)
        #expect(SQLiteVersion.libraryVersionNumber >= SQLiteVersion.minimumSupported)
        #expect(SQLiteVersion.dotted(3_043_002) == "3.43.2")
        try SQLiteVersion.check(libraryVersion: 3_043_000)
        #expect(throws: SQLiteError.versionTooOld(found: 3_042_999, required: 3_043_000)) {
            try SQLiteVersion.check(libraryVersion: 3_042_999)
        }
    }

    @Test("an execution result still reports changes and the last row id, though only the package builds one")
    func executionResultIsReadable() async throws {
        let db = try SQLiteDatabase.inMemory()
        try await db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
        let result = try await db.execute("INSERT INTO t (v) VALUES (?)", ["a"])
        #expect(result.changes == 1)
        #expect(result.lastInsertRowID == 1)
    }
}
