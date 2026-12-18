# Changelog

All notable changes to SwiftSQLite are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.2.0] - 2026-12-18

An additive release under the policy in "Stability": nothing public changes or goes away. It adds what BusinessMath-Persistence needs to move off GRDB.

### Added
- `SQLiteDatabase.Configuration.cacheSizeKiB` and `memoryMapSize` (`PRAGMA cache_size`, `PRAGMA mmap_size`), both `nil` by default so a connection opens exactly as before. A cache size below 1 KiB or a negative map size throws `SQLiteError.valueOutOfRange` before anything is opened. SQLite may cap `mmap_size` below the request; that is not an error.
- **`SQLiteDatabase.executeBatch(_:_:)`**: one statement run once per row of values, prepared a single time. Atomic outside a transaction (it opens its own, so a failure on any row rolls back every earlier one); inside `transaction(_:)` it joins the caller's. A row with the wrong number of values throws `SQLiteError.bind` naming the row (`row 3: ...`), and nothing is written. Each row binds separately, so SQLite's parameter cap does not limit the batch. Benchmarked on 10,000 single-row inserts, three runs: 16.3 ms through `executeBatch`, 25.3 ms as separate `execute` calls in one transaction (36% less), and about 176 ms as separate calls with no transaction. It was built because the benchmark justified it. 13 tests (`BatchExecuteTests` 10, plus 3 in `EngineSeamTests`).
- **Custom aggregate functions.** `SQLiteAggregate` (a protocol: `init()`, `mutating step(_:)`, `finalize()`), `SQLiteFunction.aggregate(_:arguments:deterministic:_:)` and `SQLiteDatabase.Configuration.functions`. A function is registered as the connection opens and SQL can call it by name: `SELECT sector, stdev(pe) FROM equities GROUP BY sector`. An error thrown from `step` or `finalize` fails the statement with `SQLiteError.step` and leaves the connection usable. The function name is a `StaticString`, so a name is code and never data; an argument count outside 0 to 127 throws `valueOutOfRange` before anything is opened. Aggregates only: a scalar form can be added later as a minor release, whereas every symbol shipped now is frozen. The C callbacks live in `Engine/SystemSQLiteFunctions.swift`, behind the engine seam, so a different engine registers functions its own way.
- 18 tests for functions (`AggregateFunctionTests`; the first test pins Excel's `STDEV(2,4,4,4,5,5,7,9)` = 2.138089935, which separates the sample figure from the population 2.0), and the memory is checked two ways: the full suite passes under the address sanitizer, and two tests count live aggregate states after a statement fails or is abandoned part way. Breaking the release on purpose makes both fail.
- 18 tests (140 in all) before functions: `CacheSettingsTests` (7), `EngineSeamTests` (10), and `InsertBenchmarkTests` (1), a measurement that prints wall time for 10,000 inserts.

### Verified
- **Platforms, 2026-12-18, all 173 tests passing:** Linux (Ubuntu x86_64, Swift 6.4.3, SQLite 3.46.1, through `CSwiftSQLite`, which exercises the new C callbacks there), the iOS 27.3 simulator (iPhone 18 Pro) and the visionOS 27.3 simulator (Apple Vision Pro), both on SQLite 3.54.0. iOS and visionOS had never been built before. These are simulators on the newest runtimes: the declared floors (iOS 17, visionOS 1, macOS 14) and physical devices are still unverified, and watchOS and tvOS have not been built.

### Changed (internal, no public symbol)
- **An engine seam.** `SQLiteDatabase` now runs SQL through an internal `SQLiteEngine` and `SQLiteConnection` protocol, and the system SQLite is the one engine. `SQLiteStatement.swift` is replaced by `Engine/SystemSQLiteEngine.swift`, which is the only file that imports `SQLite3` or `CSwiftSQLite`. This is groundwork for running over a different SQLite-compatible engine; the protocol stays internal until a second engine has shaped it. See `project/plans/upcoming/EngineSeam.md`.
- The actor no longer holds a raw pointer, which removes its `nonisolated(unsafe)` property and the justification comment it needed.
- Measured against 1.1.0 on the same machine, three alternating runs each: 10,000 single-statement inserts 176.3 ms before and 178.7 ms after (+1.4%); 10,000 inserts in one transaction 24.8 ms before and 25.1 ms after (+1.1%). The bar was 2%.
- The 129 existing tests pass with no assertion edited.

## [1.1.0] - 2026-12-17

An additive release under the policy in "Stability": nothing public changes or goes away.

### Added
- `SQLiteDatabase.forEachRow(_:_:_:)`: visits a result one row at a time, so memory does not grow with its size. A failure after some rows throws; the body has already seen them.
- `SQLiteDatabase.readTransaction(_:)`: one unchanging view of the file across several statements, without the write lock. Writes inside it are refused with `SQLiteError.readOnly`.
- 11 tests in `RowStreamingTests` (122 in all).

### Fixed
- `scripts/check-api.sh` failed on its own documentation, which names `@_exported`; it now searches Swift sources only.

## [1.0.0] - 2026-12-13

The first stable release: same code as 0.2.1 apart from two symbols made `internal`. The public API is frozen on purpose and the
package follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html) from here. What is frozen, the closed enums, the `user_version`
contract and the policy are in the DocC article "Stability"; the public symbols are listed in `project/api/` and checked by `scripts/check-api.sh`.
No behaviour changed.

### Breaking (two symbols, from 0.2.1)
- **`SQLIdentifier` is now `internal`.** No API accepted one, so a public type froze a promise with no content. Migration: none for a caller that
  never named it (SwiftEnrollment, SwiftPasskeyServer, SwiftMCPServer and SwiftDiagnosticsHub do not, checked by grep of each `origin/main`, 2026-12-13).
  A caller that validated an identifier with it must validate the name itself. **`SQLiteError.invalidIdentifier(_:)` stays public** and is frozen with
  the rest of the enum, because SwiftDiagnosticsHub switches over it.
- **`SQLiteDatabase.ExecutionResult.init(changes:lastInsertRowID:)` is now `internal`.** Only the package builds a result. Migration: none for a caller
  that only reads `changes` and `lastInsertRowID` (SwiftDiagnosticsHub does); a test that fabricated a result must use a real `execute` call instead.
  The type and its two properties stay public.

Both appear, with the reason for each, in `project/api/breakage-allowlist.txt`, and `swift package diagnose-api-breaking-changes 0.2.1` reports
exactly these two. Everything else public in 0.2.1, including the whole `SQLiteVersion` API, is unchanged.

### Added
- `scripts/check-api.sh` and `project/api/SwiftSQLite.api.txt` (134 public symbols) and `SwiftSQLiteTesting.api.txt` (12): the committed public surface, compared on every run, plus the breaking-change check against the last tag and a check that no declaration names a type from `SQLite3` or `CSwiftSQLite`.
- `PublicContractTests` (written without `@testable`): `SQLiteError` (20 cases) and `SQLiteValue` (5) are closed, so an exhaustive `switch` with no `default` compiles; the `Configuration` enums are read with `@unknown default`; a type outside the package conforms to `SQLiteBindable` with its one requirement.
- `ManifestPolicyTests`: no branch, revision, path, exact, pre-release or 0.x dependency; the products, tools version 6.2, platform floors and Linux-only system library are the frozen ones.
- `FormatPinTests` with two fixture databases written by the 0.2.1 tag: a file stamped 2 opens, applies nothing and keeps its rows; migration 3 steps it forward; a file stamped 99 is refused with `schemaTooNew` and its bytes are unchanged; the defaults of a new file (WAL, `synchronous` FULL, foreign keys on, 5 s busy timeout, mode 0600, directories 0700).
- DocC article "Stability": the frozen list, the on-disk contract, the SemVer policy (a new `SQLiteError` case is a major; new cases of the `Configuration` input enums are a minor), dependencies and platforms.
- 21 tests (111 in all), passing on macOS and on Ubuntu x86_64.

### Verified
- macOS arm64 (macOS 27 SDK, SQLite 3.54.0) and Linux (Ubuntu x86_64, Swift 6.4.3, SQLite 3.46.1, run on Starscream 2026-12-13): the whole suite, 111 tests. The 3.43.0 floor was verified on these two.
- **Not verified:** the SQLite version that macOS 14 and iOS 17 carry; iOS, watchOS, tvOS and visionOS (declared floors, never built); Android, musl and other distributions. Apple platforms use the system SQLite. The package fails closed when it is below the floor.

### Changed
- The `SQLiteVersion.minimumSupported` documentation no longer says the 3.43.0 floor is what macOS 14 and iOS 17 ship.
- `Package.swift`: the test target excludes `Fixtures` (read through `#filePath`), so SwiftPM does not warn about unhandled files.
- README: Linux status corrected (it said both verified and unverified), the stale adoption table replaced with who uses the package, the platform claims limited to what was run.
- `Package.resolved` is now tracked (as in SwiftEnrollment and SwiftWebAuthn).

### Repin note for dependents
A requirement of `from: "0.2.1"` means 0.2.1 up to 1.0.0 and cannot reach 1.0.0; SwiftDiagnosticsHub's `.upToNextMinor(from: "0.2.1")` cannot either. Each dependent edits its manifest to require version 1.0.0 or later.

## [0.2.1] - 2026-12-02

### Fixed
- **Two connections opening one new database at the same moment could fail with `busy`, despite the busy timeout.** SQLite does not call the busy handler for every lock the journal-mode setup needs (a connection holding a read lock that asks to upgrade is refused at once, to avoid a deadlock), so the switch to write-ahead logging on a brand-new database could answer "database is locked" immediately. Found by the SwiftMCPServer session while building its SQLite key store: about 31% of opens failed on Linux (Ubuntu x86_64, SQLite 3.46.1) and about 1% on macOS. The setup step is now repeated while it answers `busy`, with a short growing pause, until the configured busy timeout has passed, as the busy handler would have done. Opening an existing database is unchanged.
- `ConcurrentOpenTests`: two connections opening and migrating a new database together, 300 rounds. It failed 4 to 8 of 600 opens on macOS before the fix and none after, in three runs; it passes on Linux in three runs, and the whole suite (90 tests) passes on both.

## [0.2.0] - 2026-12-02

### Added
- **`SQLiteDatabase.backup(to:fileMode:directoryMode:)`**: a consistent copy of the database as one committed state, even while another connection writes. SQLite refuses to write into a file that already exists (even an empty one), so the copy is written into a private 0700 directory beside the destination, given its mode (0600 by default), then hard-linked into place: an existing destination is refused and left as it was, a failure leaves no file behind, and the copy is never readable by others while it is written. Missing parent directories are created with `directoryMode` (0700). A spike on 2026-12-02 had shown that a plain `VACUUM INTO` creates the copy mode 0644.
- 6 tests in `BackupTests` (the rows and integrity check, owner-only modes under umask 0, an existing destination refused, failure leaves nothing, a copy taken while another connection writes, the source unaffected); 89 tests in all.

### Verified
- Linux: the whole suite passes on Ubuntu x86_64, Swift 6.4.3, system SQLite 3.46.1 (2026-12-02, run on Starscream). The README had said Linux was unverified.

### Corrected
- The README said no project had adopted the package. SwiftDiagnosticsHub and SwiftEnrollment depend on it.

## [0.1.0] - 2026-11-09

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

[1.2.0]: https://github.com/jpurnell/SwiftSQLite/compare/1.1.0...1.2.0
[1.1.0]: https://github.com/jpurnell/SwiftSQLite/compare/1.0.0...1.1.0
[1.0.0]: https://github.com/jpurnell/SwiftSQLite/compare/0.2.1...1.0.0
[0.2.1]: https://github.com/jpurnell/SwiftSQLite/compare/0.2.0...0.2.1
[0.2.0]: https://github.com/jpurnell/SwiftSQLite/compare/0.1.0...0.2.0
[0.1.0]: https://github.com/jpurnell/SwiftSQLite/releases/tag/0.1.0
