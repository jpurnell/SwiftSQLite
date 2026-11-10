import SwiftSQLite

extension SQLiteDatabase {
    /// Applies only the migrations up to and including `version`, to build a database as an older release left it.
    ///
    /// This is the technique swift-oauth's tests use (a store opened at an older schema version), without a hook in production
    /// code: the older file is made by running a prefix of the real migrations. Then run the full list and assert that only
    /// the later ones ran and that the data survived.
    /// - Parameters:
    ///   - migrations: the full list.
    ///   - version: the newest version to apply.
    /// - Returns: the versions applied.
    /// - Throws: ``SQLiteError``.
    @discardableResult
    public func migrate(_ migrations: [SQLiteMigration], upTo version: Int) throws(SQLiteError) -> [Int] {
        try migrate(migrations.filter { $0.version <= version })
    }
}
