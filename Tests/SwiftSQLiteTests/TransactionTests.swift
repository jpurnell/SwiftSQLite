import Foundation
import Testing
@testable import SwiftSQLite
import SwiftSQLiteTesting

private struct Planned: Error, Equatable {}

@Suite("Transactions")
struct TransactionTests {
    @Test("a transaction commits its writes and returns the body's value", arguments: StoreKind.allCases)
    func commit(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE t (v INTEGER)")
        let result = try await db.transaction { db throws(SQLiteError) in
            try db.execute("INSERT INTO t VALUES (?)", [1])
            try db.execute("INSERT INTO t VALUES (?)", [2])
            return 42
        }
        #expect(result == 42)
        let count = try await db.first("SELECT COUNT(*) FROM t") { row throws(SQLiteError) in try row.int(0) }
        #expect(count == 2)
    }

    @Test("a thrown SQLiteError rolls everything back and is rethrown", arguments: StoreKind.allCases)
    func rollbackOnThrow(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE t (k TEXT UNIQUE)")
        try await db.execute("INSERT INTO t VALUES (?)", ["keep"])
        await #expect(throws: SQLiteError.self) {
            try await db.transaction { db throws(SQLiteError) in
                try db.execute("INSERT INTO t VALUES (?)", ["new"])
                try db.execute("INSERT INTO t VALUES (?)", ["keep"]) // unique violation
            }
        }
        let keys = try await db.query("SELECT k FROM t ORDER BY k") { row throws(SQLiteError) in try row.text(0) }
        #expect(keys == ["keep"])
        // The connection is usable afterwards: the failed transaction did not leave one open.
        try await db.execute("INSERT INTO t VALUES (?)", ["after"])
    }

    @Test("a transaction inside a transaction is refused and the outer one survives", arguments: StoreKind.allCases)
    func nested(kind: StoreKind) async throws {
        let (db, holder) = try kind.make()
        defer { withExtendedLifetime(holder) {} }
        try await db.execute("CREATE TABLE t (v INTEGER)")
        await #expect(throws: SQLiteError.nestedTransaction) {
            try await db.transaction { db throws(SQLiteError) in
                try db.execute("INSERT INTO t VALUES (1)")
                try db.transaction { _ throws(SQLiteError) in }
            }
        }
        let count = try await db.first("SELECT COUNT(*) FROM t") { row throws(SQLiteError) in try row.int(0) }
        #expect(count == 0)
    }
}
