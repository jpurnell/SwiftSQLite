# Changelog

All notable changes to SwiftSQLite are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## 0.1.0 - 2026-11-09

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


### Decisions
- **SQLite version floor 3.43.0** (`3_043_000`). The current release is 3.54.1 (2026-10-16); recent advisories include
  CVE-2025-6965 (fixed 3.50.2), CVE-2025-7709 (3.51.2) and CVE-2026-11822 / CVE-2026-11824 (FTS5, fixed 3.53.2). A floor at any of
  those would make the package refuse to open on macOS 14 and iOS 17, whose system SQLite is believed to be 3.43.x (UNVERIFIED: not
  checked on a macOS 14 or iOS 17 system; the 3.54.0 library on the macOS 27 build machine is not representative). Apple patches its
  own library without changing the number. So the default floor is what the deployment targets can meet, and
  `Configuration.minimumVersion` raises it where the library is under the deployer's control.
- **Isolated deinit** was tried and does not compile at the macOS 14 deployment floor (needs macOS 15.4), so the handle is the one
  `nonisolated(unsafe)`, with a `// Justification:` comment.
- **Time storage default** is INTEGER milliseconds since the epoch; REAL seconds is the explicit `SQLiteTimeStorage.realSeconds`.
- Linux is written (`CSwiftSQLite`, `#if canImport` branches) and UNVERIFIED.
