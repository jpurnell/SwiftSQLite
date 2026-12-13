#if canImport(Darwin)
import SQLite3
#else
import CSwiftSQLite
#endif

/// The SQLite library version this package requires, and the check that enforces it.
///
/// A stale system library fails closed: `SQLiteDatabase` refuses to open when `sqlite3_libversion_number()` is below
/// the floor. See ``minimumSupported`` for how the value was chosen.
public enum SQLiteVersion {
    /// The lowest `sqlite3_libversion_number()` the package opens under: `3_043_000`, SQLite 3.43.0.
    ///
    /// This is the single constant to change. On Apple platforms the package uses the system SQLite. The floor was
    /// checked on current macOS and on Ubuntu (SQLite 3.46.1); the SQLite version that macOS 14 and iOS 17 carry has
    /// not been verified, and a library below the floor makes the package refuse to open (it fails closed). It is a
    /// *floor*, not a recommendation: a deployment that links a newer SQLite (a Linux server) should raise it through
    /// `SQLiteDatabase.Configuration.minimumVersion`. Apple back-ports security fixes into its own library without
    /// changing the version number, so on Apple platforms the number understates patch level.
    public static let minimumSupported: Int32 = 3_043_000

    /// The linked library's `sqlite3_libversion_number()`.
    public static var libraryVersionNumber: Int32 { sqlite3_libversion_number() }

    /// Throws if `libraryVersion` is below the floor, or below `minimum` when the caller asks for more than the floor.
    /// - Parameters:
    ///   - libraryVersion: the version to test, for the real library or an injected value.
    ///   - minimum: a caller's own floor. The effective floor is the larger of this and ``minimumSupported``.
    /// - Throws: ``SQLiteError/versionTooOld(found:required:)``.
    public static func check(libraryVersion: Int32, minimum: Int32 = minimumSupported) throws(SQLiteError) {
        let required = max(minimum, minimumSupported)
        guard libraryVersion >= required else { throw .versionTooOld(found: libraryVersion, required: required) }
    }

    /// `3_043_002` as `"3.43.2"`.
    public static func dotted(_ number: Int32) -> String {
        "\(number / 1_000_000).\((number / 1000) % 1000).\(number % 1000)"
    }
}
