# Changelog

All notable changes to SwiftSQLite are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Package skeleton: library products `SwiftSQLite` and `SwiftSQLiteTesting`, a Linux-only system-library target `CSwiftSQLite`.
- `SQL` (literal-only statement text), `SQLIdentifier`, `SQLiteValue`, `SQLiteBindable`, `SQLiteError`.
- Time helpers: integer milliseconds by default, REAL seconds explicitly, throwing on a date that does not fit.
- `SQLiteVersion`: the minimum-version floor (3.43.0) and its check.
- `SQLiteDatabase` actor: file and in-memory opens, owner-only file created before SQLite opens it (0600), parent directories 0700,
  busy timeout (5 s), `FULLMUTEX`, WAL and `synchronous = FULL` and `foreign_keys` set and read back, a read-only mode, bound
  statements, typed `SQLiteRow` reads, `transaction {}` (`BEGIN IMMEDIATE`, rollback on throw), introspection.
- A step that fails after some rows throws and returns no partial rows.
- `SwiftSQLiteTesting`: `TemporaryDatabase`, `BusyLock`, `CorruptFile`.
- DocC article "Opening a database safely".
- `SQLiteMigration` and `SQLiteDatabase.migrate(_:)` on `PRAGMA user_version`: each migration and its stamp are one transaction,
  a file newer than the code is refused (`schemaTooNew`) and left unchanged, an unversioned legacy file is adopted through an
  idempotent migration 1, and the list is validated before anything changes. DocC article "Adopting an existing database".
- `SwiftSQLiteTesting`: `migrate(_:upTo:)` to build an older database from a prefix of the real migrations.

[Unreleased]: https://example.invalid/SwiftSQLite/compare/HEAD
