# Stability

What 1.0.0 promises, what it does not, and which changes cost a major version.

## Overview

From 1.0.0 the package follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html). The list of public symbols of both
products is committed in `project/api/`, and `scripts/check-api.sh` compares the code against it and against the last tag, so a
change to the public surface is a visible edit and never an accident. Run it before tagging. The two approved breaks since 0.2.1
are listed, each with its reason, in `project/api/breakage-allowlist.txt`.

A dependent requires it with `.package(url: "https://github.com/jpurnell/SwiftSQLite.git", from: "1.0.0")`, which admits every 1.x release.

### What is frozen

Any change to these is a major version. Name and shape: the declarations in `project/api/SwiftSQLite.api.txt` and
`project/api/SwiftSQLiteTesting.api.txt`.

- In `SwiftSQLite`: ``SQLiteDatabase`` (`init(path:configuration:)`, `inMemory(configuration:)`, `execute`, `query`, `first`,
  `transaction`, `readTransaction`, `forEachRow`, `executeScript`, `migrate`, `userVersion`, `journalMode`, `tableNames`, `columnNames(table:)`, `integrityCheck`,
  `executeBatch`, `backup(to:fileMode:directoryMode:)` and `close`), ``SQLiteDatabase/Configuration`` with its `Access`, `Journal` and
  `Synchronous` enums, its `cacheSizeKiB`, `memoryMapSize` and `functions` fields, and every default (the first two `nil`, the third empty),
  ``SQLiteAggregate`` (`init()`, `step(_:)`, `finalize()`) and ``SQLiteFunction`` (`aggregate(_:arguments:deterministic:_:)`, `name`, `argumentCount`, `isDeterministic`), `SQLiteDatabase.ExecutionResult` (read only: `changes` and `lastInsertRowID`),
  ``SQLiteMigration``, ``SQLiteRow``, ``SQLiteValue``, ``SQLiteBindable`` with its conformances, ``SQLiteTimeStorage``, ``SQL``,
  ``SQLiteError`` and ``SQLiteVersion`` (`minimumSupported`, `libraryVersionNumber`, `check(libraryVersion:minimum:)`, `dotted(_:)`).
- In `SwiftSQLiteTesting`: `TemporaryDatabase`, `BusyLock`, `CorruptFile` and `migrate(_:upTo:)`. The test-support product is frozen on
  the same terms, because dependents' test suites use it.
- **Behaviour**, pinned by tests: SQL is literal-only; `Int` is bound as a 64-bit integer; a `Date` that does not fit throws; a step
  that fails after some rows returns no partial result; a new file is created mode 0600 before SQLite opens it and its parent
  directories 0700; the open sequence sets WAL, `synchronous = FULL`, foreign keys on and a 5 second busy timeout, and reads each back;
  `transaction` is `BEGIN IMMEDIATE` with rollback, `readTransaction` is `BEGIN DEFERRED` with writes refused, and a nested one is refused; the SQLite version floor is checked before
  anything is created; `backup(to:)` never overwrites and leaves nothing behind on failure; `executeBatch` is atomic outside a transaction
  and joins the caller's inside one; an error thrown from an aggregate's `step` or `finalize` fails the statement with `SQLiteError.step` and leaves
  the connection usable; a function's argument count is checked (0 to 127) before anything is opened; a `cacheSizeKiB` below 1 or a negative `memoryMapSize` is refused,
  and SQLite capping `mmap_size` below the request is not an error.

### The on-disk contract

SwiftSQLite has no file format of its own: the file is a SQLite 3 database. What 1.0.0 freezes is how it uses `PRAGMA user_version`.

- The stamp equals the highest migration version applied (1, 2, 3, with no gaps).
- Each migration and its stamp are one transaction.
- A file whose stamp is higher than the newest migration is refused with ``SQLiteError/schemaTooNew(stored:supported:)`` and left
  byte for byte unchanged.
- A file at stamp 0 that already holds tables is adopted by an idempotent migration 1.
- The migration list is validated (no gap, duplicate or version below 1) before anything changes.
- The package never writes `application_id`. The journal mode (WAL) is persistent in the file; opening with
  ``SQLiteDatabase/Configuration/Journal/delete`` converts it.
- A caller must not set `user_version` itself.

Two fixture databases written by the 0.2.1 release, one stamped 2 and one stamped 99, are committed and tested: a file written by 0.2.1
opens under 1.x, applies nothing, and keeps its rows.

### What is not frozen

`SQLiteEngine`, `SQLiteConnection` and `SystemSQLiteEngine` (the internal seam between the actor and the SQLite library, kept internal until a second
engine has shaped it), `FilePermissions`, `SQLiteResultCode`, `SQL.init(trusted:)` and `CSwiftSQLite` (all internal, and the system
library's name is not part of the contract), the wording of this documentation, the text of ``SQLiteError`` descriptions, the exact
text of SQLite's own messages, and anything `internal`. Two symbols were made internal for 1.0.0: `SQLIdentifier` (no API accepted
one; the ``SQLiteError/invalidIdentifier(_:)`` case stays public and frozen) and `SQLiteDatabase.ExecutionResult.init(changes:lastInsertRowID:)`
(only the package builds a result; its properties stay public).

### The policy

| Change | Version |
|---|---|
| A fix with no public change (0.2.1 is the model), a documentation change, a test change, a widened dependency range | patch |
| An addition: a type, a member, a default argument, a migration helper, a `SwiftSQLiteTesting` helper | minor |
| A new field on ``SQLiteDatabase/Configuration`` with a default | minor |
| A new case of ``SQLiteDatabase/Configuration/Access``, ``SQLiteDatabase/Configuration/Journal`` or ``SQLiteDatabase/Configuration/Synchronous`` | minor, and consumers must write `@unknown default` |
| Raising the swift-tools-version, when every host in the portfolio still resolves it, announced in the CHANGELOG | minor |
| A removed or renamed public symbol, or a changed signature | major |
| A new case of ``SQLiteError`` | major |
| A new case of ``SQLiteValue``, or a new requirement on ``SQLiteBindable`` | major |
| A changed default of ``SQLiteDatabase/Configuration`` (journal, synchronous, busy timeout, file and directory modes, foreign keys) | major |
| Raising ``SQLiteVersion/minimumSupported`` above 3.43.0, or raising a platform floor in `Package.swift` | major |
| Changing the typed-throws error type, or the `isolated SQLiteDatabase` closure shape of `transaction` or ``SQLiteMigration`` | major |
| Any change to the on-disk contract above | major |

**Closed enums.** The package is distributed as source, so Swift has no way to mark an enum open: adding a case is always
source-breaking for a consumer that switches exhaustively. ``SQLiteError`` and ``SQLiteValue`` are therefore closed: a consumer may
switch over them without `default` (SwiftDiagnosticsHub does, naming all 20 error cases), and a new case is a major release. There is no
catch-all `other` case and there will not be one: it would weaken every consumer's switch for a hypothetical. A test written without
`@testable` compiles that exhaustive switch.

**Input enums.** ``SQLiteDatabase/Configuration/Access``, ``SQLiteDatabase/Configuration/Journal`` and
``SQLiteDatabase/Configuration/Synchronous`` are values a consumer sets, not values it switches over, so a new case is a minor release.
A consumer that does switch over one must end the switch with `@unknown default`. A test compiles that clause.

### Dependencies

None at runtime. The system SQLite library is the only thing linked. `swift-docc-plugin` is declared for documentation only, `from` a
released 1.x version, and a test reads `Package.swift` and refuses a branch, revision, path, exact, pre-release or 0.x requirement. No
type from `SQLite3` or `CSwiftSQLite` appears in a public declaration, and nothing is re-exported with `@_exported`
(`scripts/check-api.sh` checks both).

### Platforms and the system library

On Apple platforms the package uses the SDK's system SQLite through the `SQLite3` module. The manifest names no pkg-config or Homebrew
provider there: Homebrew's copy is arm64 only and breaks the x86_64 half of a universal build. On Linux the `CSwiftSQLite` system
library target uses pkg-config `sqlite3` and the apt provider `libsqlite3-dev`, so a Linux host needs `libsqlite3-dev` installed.

The platform floors in `Package.swift` are macOS 14, iOS 17, watchOS 10, tvOS 17 and visionOS 1, and raising one is a major release.
**Verified platforms** are macOS (arm64, the macOS 27 SDK's SQLite 3.54.0), Ubuntu x86_64 (Swift 6.4.3, SQLite 3.46.1), and the iOS 27.3 and
visionOS 27.3 simulators (SQLite 3.54.0), where the whole suite (173 tests at 1.2.0) passes. The 3.43.0 floor was verified on those. The SQLite version that macOS 14 and
iOS 17 carry has **not** been verified, and the package fails closed if the system library is below the floor. The simulators are the newest runtimes, not the floors, and no
physical device has been tried; watchOS and tvOS are declared in the manifest and have never been built; Android, musl and other Linux distributions have not been tried. The README says the same.

### Concurrency

One actor per connection, and the connection is also opened `FULLMUTEX`. The three targets enable the `ApproachableConcurrency`
upcoming feature, which bundles `NonisolatedNonsendingByDefault`; that changes where a nonisolated `async` function runs, and
`BusyLock.acquire(on:)` and `release()` are such functions in a public class. Their behaviour for a caller on the main actor is not pinned
by a test and has not been verified separately, so it is not part of the contract; the setting itself is part of the manifest. A single
connection serves one actor, and there is no reader pool (one would be additive).
