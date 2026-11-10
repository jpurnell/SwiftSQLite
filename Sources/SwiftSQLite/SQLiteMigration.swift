/// One numbered step in a database's schema history.
///
/// Versions are 1, 2, 3 and so on, with no gaps and no duplicates. A migration is either a list of literal statements or a
/// closure for a data rewrite that needs code; either way it runs inside the transaction that ``SQLiteDatabase/migrate(_:)``
/// opens for it.
public struct SQLiteMigration: Sendable {
    /// The schema version this migration produces. At least 1.
    public let version: Int
    /// A short name, for people reading a failure.
    public let name: String
    let action: @Sendable (isolated SQLiteDatabase) throws(SQLiteError) -> Void

    /// A migration made of literal statements, run in order. A step may hold several statements.
    /// - Parameters:
    ///   - version: the schema version this migration produces.
    ///   - name: a short name.
    ///   - steps: the statements, as literals.
    public init(version: Int, name: String, steps: [SQL]) {
        self.version = version
        self.name = name
        self.action = { database throws(SQLiteError) in
            for step in steps { try database.executeScript(step) }
        }
    }

    /// A migration that needs code: a data rewrite, say. `apply` is synchronous and runs isolated to the database, inside
    /// the migration's transaction, so everything it does is rolled back if it throws.
    /// - Parameters:
    ///   - version: the schema version this migration produces.
    ///   - name: a short name.
    ///   - apply: the work to do.
    public init(version: Int, name: String, apply: @escaping @Sendable (isolated SQLiteDatabase) throws(SQLiteError) -> Void) {
        self.version = version
        self.name = name
        self.action = apply
    }
}

extension SQLiteDatabase {
    /// Brings the file to the newest version in `migrations`, applying only the ones it has not yet seen.
    ///
    /// Each migration and the `PRAGMA user_version` stamp that follows it are one transaction: a failure leaves the file at the
    /// previous version with the migration's changes undone. The list is sorted by version first and must run 1, 2, 3 with no
    /// gaps or duplicates; it is validated before anything changes. A file with no version stamp (version 0) whose tables
    /// already exist is adopted by making migration 1 idempotent (`CREATE TABLE IF NOT EXISTS`): on that file it changes
    /// nothing and stamps version 1.
    /// - Parameter migrations: every migration the code knows, oldest to newest or in any order.
    /// - Returns: the versions applied, empty if the file was already current.
    /// - Throws: ``SQLiteError/invalidMigrations(_:)``, ``SQLiteError/schemaTooNew(stored:supported:)`` if the file is newer
    ///   than the newest migration (it is left unchanged), ``SQLiteError/migrationFailed(version:message:)``,
    ///   ``SQLiteError/nestedTransaction`` if called inside a transaction, or ``SQLiteError/busy(message:)``.
    @discardableResult
    public func migrate(_ migrations: [SQLiteMigration]) throws(SQLiteError) -> [Int] {
        let ordered = migrations.sorted { $0.version < $1.version }
        for (offset, migration) in ordered.enumerated() where migration.version != offset + 1 {
            let found = ordered.map { String($0.version) }.joined(separator: ", ")
            throw .invalidMigrations("versions must run 1, 2, 3 with no gap or duplicate; found \(found)")
        }
        let stored = try userVersion()
        let newest = ordered.last?.version ?? 0
        guard stored <= newest else { throw .schemaTooNew(stored: stored, supported: newest) }

        var applied: [Int] = []
        for migration in ordered where migration.version > stored {
            do {
                try transaction { database throws(SQLiteError) in
                    try migration.action(database)
                    try database.executeScript(SQL(trusted: "PRAGMA user_version = \(migration.version)"))
                }
            } catch {
                switch error {
                case .busy, .closed, .nestedTransaction: throw error
                default: throw .migrationFailed(version: migration.version, message: error.description)
                }
            }
            applied.append(migration.version)
        }
        return applied
    }
}
