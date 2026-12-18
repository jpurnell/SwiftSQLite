import Foundation
import Testing
import SwiftSQLite
import SwiftSQLiteTesting

/// A measurement, not a pass/fail gate: wall time for 10,000 single-row inserts, each its own statement, through `execute`, and the same
/// inside one transaction. It prints the figures so a change that touches the statement path (the engine seam, a statement cache) can be
/// compared with the tree before it. The assertions only check that the work was done.
@Suite("Insert benchmark")
struct InsertBenchmarkTests {
    private static let rows = 10_000

    private func time(_ body: () async throws -> Void) async rethrows -> Double {
        let clock = ContinuousClock()
        let start = clock.now
        try await body()
        let elapsed = clock.now - start
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    @Test("10,000 inserts: autocommit, one transaction, and executeBatch")
    func inserts() async throws {
        var configuration = SQLiteDatabase.Configuration()
        configuration.synchronous = .normal
        let holder = try TemporaryDatabase(configuration: configuration)
        let database = holder.database
        try await database.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, a INTEGER NOT NULL, b TEXT NOT NULL)")

        var best = (single: Double.infinity, batched: Double.infinity, reused: Double.infinity)
        let parameters: [[any SQLiteBindable]] = (0..<Self.rows).map { [$0, "row"] }
        for _ in 0..<5 {
            try await database.execute("DELETE FROM t")
            let batched = try await time {
                try await database.transaction { database throws(SQLiteError) in
                    for index in 0..<Self.rows { _ = try database.execute("INSERT INTO t (a, b) VALUES (?, ?)", [index, "row"]) }
                }
            }
            try await database.execute("DELETE FROM t")
            let reused = try await time {
                try await database.executeBatch("INSERT INTO t (a, b) VALUES (?, ?)", parameters)
            }
            try await database.execute("DELETE FROM t")
            let single = try await time {
                for index in 0..<Self.rows { try await database.execute("INSERT INTO t (a, b) VALUES (?, ?)", [index, "row"]) }
            }
            best = (min(best.single, single), min(best.batched, batched), min(best.reused, reused))
        }
        let count = try await database.first("SELECT count(*) FROM t", map: { row throws(SQLiteError) in try row.int(0) })
        #expect(count == Self.rows)
        print("BENCH single-statement inserts: \((best.single * 1000).formatted(.number.precision(.fractionLength(1)))) ms for \(Self.rows)")
        print("BENCH one-transaction inserts:  \((best.batched * 1000).formatted(.number.precision(.fractionLength(1)))) ms for \(Self.rows)")
        print("BENCH executeBatch (own transaction): \((best.reused * 1000).formatted(.number.precision(.fractionLength(1)))) ms for \(Self.rows)")
    }
}
