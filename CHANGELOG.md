# Changelog

All notable changes to SwiftSQLite are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## 0.2.1 - 2026-12-02

### Fixed
- **Two connections opening one new database at the same moment could fail with `busy`, despite the busy timeout.** SQLite does not call the busy handler for every lock the journal-mode setup needs (a connection holding a read lock that asks to upgrade is refused at once, to avoid a deadlock), so the switch to write-ahead logging on a brand-new database could answer "database is locked" immediately. Found by the SwiftMCPServer session while building its SQLite key store: about 31% of opens failed on Linux (Ubuntu x86_64, SQLite 3.46.1) and about 1% on macOS. The setup step is now repeated while it answers `busy`, with a short growing pause, until the configured busy timeout has passed, as the busy handler would have done. Opening an existing database is unchanged.
- `ConcurrentOpenTests`: two connections opening and migrating a new database together, 300 rounds. It failed 4 to 8 of 600 opens on macOS before the fix and none after, in three runs; it passes on Linux in three runs, and the whole suite (90 tests) passes on both.

## 0.2.0 - 2026-12-02

### Added
- **`SQLiteDatabase.backup(to:fileMode:directoryMode:)`**: a consistent copy of the database as one committed state, even while another connection writes. SQLite refuses to write into a file that already exists (even an empty one), so the copy is written into a private 0700 directory beside the destination, given its mode (0600 by default), then hard-linked into place: an existing destination is refused and left as it was, a failure leaves no file behind, and the copy is never readable by others while it is written. Missing parent directories are created with `directoryMode` (0700). A spike on 2026-12-02 had shown that a plain `VACUUM INTO` creates the copy mode 0644.
- 6 tests in `BackupTests` (the rows and integrity check, owner-only modes under umask 0, an existing destination refused, failure leaves nothing, a copy taken while another connection writes, the source unaffected); 89 tests in all.

### Verified
- Linux: the whole suite passes on Ubuntu x86_64, Swift 6.4.3, system SQLite 3.46.1 (2026-12-02, run on Starscream). The README had said Linux was unverified.

### Corrected
- The README said no project had adopted the package. SwiftDiagnosticsHub and SwiftEnrollment depend on it.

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
