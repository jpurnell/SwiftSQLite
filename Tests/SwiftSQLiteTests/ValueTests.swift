import Foundation
import Testing
@testable import SwiftSQLite

/// Run-time conformance checks, so the compiler does not fold them to constants.
private func isInterpolatable(_ type: Any.Type) -> Bool { type is any ExpressibleByStringInterpolation.Type }
private func isLiteralExpressible(_ type: Any.Type) -> Bool { type is any ExpressibleByStringLiteral.Type }

@Suite("SQL text is literal-only")
struct SQLTextTests {
    @Test("SQL is not string-interpolatable, so a value cannot be spliced into a statement")
    func notInterpolatable() {
        // Interpolation is rejected at compile time because SQL conforms to ExpressibleByStringLiteral
        // only. This asserts the conformance that would make the splice compile is absent.
        #expect(!isInterpolatable(SQL.self))
        #expect(isLiteralExpressible(SQL.self))
    }

    @Test("a literal keeps its exact text")
    func literalText() {
        let sql: SQL = "SELECT 1"
        #expect(sql.text == "SELECT 1")
    }

    @Test("placeholders builds one bound marker per value")
    func placeholders() {
        #expect(SQL.placeholders(3).text == "?, ?, ?")
        #expect(SQL.placeholders(1).text == "?")
        #expect(SQL.placeholders(0).text == "")
        #expect(SQL.placeholders(-4).text == "")
    }

    @Test("concatenation joins statement text")
    func concatenation() {
        let sql: SQL = "SELECT id FROM t WHERE id IN (" + SQL.placeholders(2) + ")"
        #expect(sql.text == "SELECT id FROM t WHERE id IN (?, ?)")
    }

    @Test("identifiers accept ASCII names and reject everything else")
    func identifiers() throws {
        #expect(try SQLIdentifier("events_2").name == "events_2")
        #expect(try SQLIdentifier("_x").name == "_x")
        for bad in ["", "2abc", "a b", "a;b", "a\"b", "caf\u{E9}", "a-b", "a'b"] {
            #expect(throws: SQLiteError.invalidIdentifier(bad)) { try SQLIdentifier(bad) }
        }
    }
}

@Suite("Time conversion")
struct TimeTests {
    @Test("1970-01-01T00:00:01.5Z is 1500 milliseconds")
    func knownMilliseconds() throws {
        #expect(try Date(timeIntervalSince1970: 1.5).sqliteMilliseconds() == 1500)
    }

    @Test("a date before the epoch floors toward negative infinity")
    func negative() throws {
        #expect(try Date(timeIntervalSince1970: -0.0015).sqliteMilliseconds() == -2)
        #expect(try Date(timeIntervalSince1970: -1).sqliteMilliseconds() == -1000)
    }

    @Test("a date that does not fit throws instead of storing zero")
    func outOfRange() {
        for bad in [Date(timeIntervalSince1970: .infinity), Date(timeIntervalSince1970: -.infinity),
                    Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: 1e300)] {
            #expect(throws: SQLiteError.self) { try bad.sqliteMilliseconds() }
        }
    }

    @Test("distantFuture and distantPast are representable")
    func distant() throws {
        // 64_092_211_200 seconds is 4001-01-01; times 1000.
        #expect(try Date.distantFuture.sqliteMilliseconds() == 64_092_211_200_000)
        #expect(try Date.distantPast.sqliteMilliseconds() == -62_135_769_600_000)
    }

    @Test("REAL seconds are explicit and keep the fraction")
    func realSeconds() throws {
        #expect(try Date(timeIntervalSince1970: 1.5).sqliteSeconds().bitPattern == (1.5 as Double).bitPattern)
        #expect(throws: SQLiteError.self) { try Date(timeIntervalSince1970: .nan).sqliteSeconds() }
    }

    @Test("the storage choice picks the bound class")
    func storage() throws {
        let date = Date(timeIntervalSince1970: 2.25)
        #expect(try date.sqliteValue(as: .integerMilliseconds) == .integer(2250))
        #expect(try date.sqliteValue(as: .realSeconds) == .real(2.25))
        #expect(try date.sqliteValue() == .integer(2250))
    }

    @Test("reading milliseconds and seconds back gives the same instant")
    func decode() {
        #expect(Date(sqliteMilliseconds: 1500).timeIntervalSince1970.bitPattern == (1.5 as Double).bitPattern)
        #expect(Date(sqliteSeconds: 1.5).timeIntervalSince1970.bitPattern == (1.5 as Double).bitPattern)
    }
}

@Suite("Bindable values")
struct BindableTests {
    @Test("Int widens to an integer, never text; Bool is 0 or 1")
    func scalars() throws {
        #expect(try 42.sqliteValue() == .integer(42))
        #expect(try Int64.max.sqliteValue() == .integer(9_223_372_036_854_775_807))
        #expect(try true.sqliteValue() == .integer(1))
        #expect(try false.sqliteValue() == .integer(0))
        #expect(try 1.5.sqliteValue() == .real(1.5))
        #expect(try "x".sqliteValue() == .text("x"))
        #expect(try [UInt8]([1, 2]).sqliteValue() == .blob([1, 2]))
    }

    @Test("optionals bind NULL for nil")
    func optionals() throws {
        let none: Int? = nil
        let some: Int? = 7
        #expect(try none.sqliteValue() == .null)
        #expect(try some.sqliteValue() == .integer(7))
    }

    @Test("a non-finite Double is bound as it is (SQLite stores NaN as NULL), a date is not")
    func dateThrows() {
        #expect(throws: SQLiteError.self) { try Date(timeIntervalSince1970: .infinity).sqliteValue() }
    }
}
