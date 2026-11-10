import Testing
@testable import SwiftSQLite

@Suite("SQLite version floor")
struct VersionFloorTests {
    @Test("the floor is 3.43.0")
    func floorValue() {
        #expect(SQLiteVersion.minimumSupported == 3_043_000)
    }

    @Test("the library on this machine satisfies the floor")
    func libraryMeetsFloor() throws {
        try SQLiteVersion.check(libraryVersion: SQLiteVersion.libraryVersionNumber)
        #expect(SQLiteVersion.libraryVersionNumber >= SQLiteVersion.minimumSupported)
    }

    @Test("a version one below the floor is refused, the floor itself and above are accepted")
    func refusal() throws {
        let below = SQLiteVersion.minimumSupported - 1
        #expect(throws: SQLiteError.versionTooOld(found: below, required: SQLiteVersion.minimumSupported)) {
            try SQLiteVersion.check(libraryVersion: below)
        }
        try SQLiteVersion.check(libraryVersion: SQLiteVersion.minimumSupported)
        try SQLiteVersion.check(libraryVersion: SQLiteVersion.minimumSupported + 1)
    }

    @Test("a caller can raise the floor but never lower it")
    func raise() throws {
        let high = SQLiteVersion.minimumSupported + 5000
        #expect(throws: SQLiteError.versionTooOld(found: high - 1, required: high)) {
            try SQLiteVersion.check(libraryVersion: high - 1, minimum: high)
        }
        let low: Int32 = 3_000_000
        #expect(throws: SQLiteError.versionTooOld(found: low, required: SQLiteVersion.minimumSupported)) {
            try SQLiteVersion.check(libraryVersion: low, minimum: 1)
        }
    }

    @Test("version numbers print as dotted versions")
    func formatting() {
        #expect(SQLiteVersion.dotted(3_043_002) == "3.43.2")
        #expect(SQLiteVersion.dotted(3_054_001) == "3.54.1")
    }
}
