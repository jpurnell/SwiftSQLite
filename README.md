# SwiftSQLite

One small, dependency-free Swift 6 wrapper over the system SQLite library, for the stores that every project in the portfolio
otherwise re-implements.

Status: 0.2.1, released 2026-12-02 (fixes a `busy` failure when two connections open one new database together; 0.2.0, the same day, added `backup(to:)`; 0.1.0 was 2026-11-09). Used by SwiftDiagnosticsHub and SwiftEnrollment (each lists it in
its `Package.swift`, checked 2026-12-02); SwiftPasskeyServer's SQLite store (0.13.0) is the next. Apple platforms are built and tested (macOS 27
toolchain, Swift 6.4). **Linux is verified as of 2026-12-02**: the whole suite (90 tests, including `backup(to:)` and the concurrent first open) passed on Ubuntu x86_64 with Swift
6.4.3 and system SQLite 3.46.1. The system SQLite shipped with macOS 14 and iOS 17 is still unverified (see the version floor below).

## Why

A survey of the portfolio found twelve hand-written copies of the same open/prepare/bind/step/finalize code, and the copies
had drifted: most set no busy timeout, most bind numbers as text, most create the database file with the process umask and
tighten it afterwards, one returns partial rows as success when a step fails mid-iteration, and only two could evolve a schema.
A fix to one never reached the others. SwiftSQLite owns those parts once. Domain stores (an outbox, a registry, an issue
table) keep only their SQL and their row mapping.

## What it guarantees

- SQL is a literal. Interpolating a value into a statement does not compile; values go through bound parameters.
- The database file is created owner-only (0600) before SQLite opens it, and parent directories are created 0700.
- `Int` is bound as a 64-bit integer, never as text. A `Date` that cannot be stored throws; it is never stored as 0.
- A statement succeeds only on `SQLITE_DONE`; a step that fails after some rows throws and returns no partial result.
- A busy timeout (5 seconds), `FULLMUTEX`, WAL with `synchronous = FULL`, and foreign keys on are the defaults, and each is read
  back after it is set.
- `backup(to:)` writes a consistent copy (`VACUUM INTO`) into a private directory beside the destination, gives it mode 0600, and links it into place: it never overwrites, never leaves a half-written copy, and is never readable by others while it is written.
- `transaction {}` is `BEGIN IMMEDIATE` with rollback on any throw; `migrate` versions the schema on `PRAGMA user_version`, refuses a
  file newer than the code, and adopts an existing unversioned database through an idempotent first migration.
- The library refuses to open below a minimum SQLite version, checked with `sqlite3_libversion_number()` before anything is created.
  The floor is one constant, `SQLiteVersion.minimumSupported` (3.43.0), and a deployment can raise it with
  `Configuration.minimumVersion`. It is 3.43.0 rather than something newer because that is what macOS 14 and iOS 17 are believed to
  ship; a higher floor would refuse to open on every such device. Apple back-ports security fixes into its library without changing the
  version number, so on Apple platforms the number understates patch level. A server that links a current SQLite (Linux) should raise
  the floor. As of 2026-11 the current release is 3.54.1, and SQLite 3.53.2 fixed two FTS5 memory-corruption CVEs.

## Use

```swift
import SwiftSQLite

let db = try SQLiteDatabase(path: url)
try await db.migrate([
    SQLiteMigration(version: 1, name: "events", steps: [
        "CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, at INTEGER NOT NULL, body TEXT NOT NULL)",
    ]),
])
try await db.execute("INSERT INTO events (at, body) VALUES (?, ?)", [Date(), "hello"])
let bodies = try await db.query("SELECT body FROM events WHERE at > ? LIMIT ?", [Date.distantPast, 10]) { row throws(SQLiteError) in
    try row.text("body")
}
```

Tests use `SwiftSQLiteTesting` (add it to test targets only): `TemporaryDatabase`, `BusyLock`, and corrupt-file helpers.

## Concurrency

`SQLiteDatabase` is an actor, and the connection is also opened `FULLMUTEX`. Its one `OpaquePointer` is the package's only
`nonisolated(unsafe)` (with its `// Justification:` comment); there is no `@unchecked Sendable`. An isolated `deinit`
would remove it, but it needs macOS 15.4 and is unavailable at this package's macOS 14 floor (tried on the 6.4 toolchain: "isolated deinit
is only available in macOS 15.4.0 or newer").

## Platforms

macOS 14, iOS 17, watchOS 10, tvOS 17, visionOS 1, on the SDK's `SQLite3`. Linux uses the `CSwiftSQLite` system-library target
(`libsqlite3-dev`); it is written and compile-checked only as far as the Apple toolchain allows, and is **unverified**.

## Migration guide for the portfolio's existing wrappers

SwiftDiagnosticsHub and SwiftEnrollment have adopted the package; the table below is the original plan and is not kept current per project. Each project adopts the package one store at a time, behind its existing domain protocol. Migration
1 of each is its current idempotent `CREATE TABLE IF NOT EXISTS` script, which is a no-op on a deployed file and stamps version 1.

| Project | What it deletes | What replaces it | Notes |
|---|---|---|---|
| SwiftDiagnosticsHub (first) | `run`, `SQLValue`, `Row`, `SQLITE_TRANSIENT`, the open/pragma code, `milliseconds`, ad-hoc `BEGIN/COMMIT` | `SQLiteDatabase`, `migrate([v1])`, `transaction {}` | its contract suite proves behaviour is preserved |
| SwiftPushHub (5 stores) | five copies of open/query/`SQLITE_TRANSIENT`/`milliseconds`, interpolated `LIMIT`/`IN` | `db.query(..., [Int, Date])` | numbers move from text-bound to integer-bound; test against a copy of the live file; back up before cutover |
| SwiftPush (and the send-cli copy) | `SQLiteDeviceRegistry`'s open/query plumbing | `SQLiteDatabase` (foreign keys on by default) | the send-cli copy becomes a dependency, not a file copy |
| FleetWatch (and FleetWatch-infoplist) | `SQLiteDatabase.swift` (the enum), the open/execute/query code of `FleetStore` and `MachineRegistry` | `SQLiteDatabase`, `fileMode: 0o600`, REAL seconds via `SQLiteTimeStorage.realSeconds` | the JSON `documents` helpers stay in FleetWatch; reconcile the `-infoplist` copy first (it is behind) |
| VaultMCP (last) | `DatabaseHandle`, the manual bind/column code, `withTransaction`, the migration loop (not its steps), its `SQLiteError` | `SQLiteDatabase(access: .readOnly)`, `migrate` | highest risk: 1,325 lines, FTS5, and a synchronous class that becomes an actor, so call sites become `async`; opts into `synchronous: .normal` for its rebuildable index |

## Documentation

DocC: `swift package generate-documentation`. The article "Opening a database safely" covers the open sequence and the rules.
