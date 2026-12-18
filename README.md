# SwiftSQLite

One small, dependency-free Swift 6 wrapper over the system SQLite library, for the stores that every project in the portfolio
otherwise re-implements.

Status: 1.1.0, 2026-12-17. From 1.0.0 the public API is frozen on purpose and the package follows Semantic Versioning: see the
DocC article "Stability" (`Sources/SwiftSQLite/SwiftSQLite.docc/Stability.md`) for what is frozen, the on-disk contract and which
changes cost a major version, and `project/api/` for the committed list of public symbols. Releases before it: 0.2.1 (2026-12-02, fixes a `busy` failure when two connections open one new database together), 0.2.0 (the same day, added `backup(to:)`) and 0.1.0 (2026-11-09).
Used by SwiftEnrollment, SwiftPasskeyServer, SwiftMCPServer and SwiftDiagnosticsHub; each lists it in its `Package.swift` (checked 2026-12-13) and moves to 1.0.0 in its own release.
**Verified platforms: macOS, Linux, and the iOS and visionOS simulators.** The whole suite (173 tests at 1.2.0) passes on macOS (arm64, macOS 27 SDK, SQLite 3.54.0), on Ubuntu
x86_64 with Swift 6.4.3 and system SQLite 3.46.1, and on the iOS 27.3 and visionOS 27.3 simulators (SQLite 3.54.0 on both). See Platforms for what is not verified.

## Install

Add `https://github.com/jpurnell/SwiftSQLite.git` as a dependency at version 1.0.0 or later (a range that admits every 1.x release), and add the
`SwiftSQLite` product to your target. Add `SwiftSQLiteTesting` to test targets only.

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
  `Configuration.minimumVersion`. Apple platforms use the system SQLite. The 3.43.0 floor was verified on current macOS and on Ubuntu
  (SQLite 3.46.1); **the SQLite version that macOS 14 and iOS 17 ship has not been verified** (the iOS 27.3 and visionOS 27.3 simulators report 3.54.0), and the package fails closed (it refuses to open) if the
  system library is below the floor. Apple back-ports security fixes into its library without changing the version number, so on Apple platforms the number understates patch level.
  A server that links a current SQLite (Linux) should raise the floor. As of 2026-11 the current release is 3.54.1, and SQLite 3.53.2 fixed two FTS5 memory-corruption CVEs.
  The linked version is public: `SQLiteVersion.libraryVersionNumber` and `SQLiteVersion.dotted(_:)`.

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

**Verified:** macOS (arm64, the macOS 27 SDK's SQLite 3.54.0); Linux (Ubuntu x86_64, Swift 6.4.3, SQLite 3.46.1, rerun with the 1.2.0 changes on 2026-12-18); the **iOS 27.3 simulator** (iPhone 18 Pro) and the
**visionOS 27.3 simulator** (Apple Vision Pro), both 2026-12-18, all 173 tests, SQLite 3.54.0. These are simulator runs on an arm64 Mac, not devices. On Apple platforms the package imports the
SDK's `SQLite3` and the manifest names no provider. On Linux it uses the `CSwiftSQLite` system-library target (pkg-config `sqlite3`), so the host needs
`libsqlite3-dev`.

**Not verified:** the manifest declares floors of macOS 14, iOS 17, watchOS 10, tvOS 17 and visionOS 1, and raising one is a major release. The simulators above are the newest runtimes, so the floors themselves
(iOS 17, visionOS 1, macOS 14) have not been run, and the SQLite version they ship is unknown (see the version floor above). No physical iOS or visionOS device has been tried. watchOS and tvOS have never been built
(their simulators are installed and could be run), and Android, musl and other Linux distributions have not been tried.

## Who uses it

SwiftEnrollment, SwiftPasskeyServer, SwiftMCPServer and SwiftDiagnosticsHub (read from their `Package.swift` on 2026-12-13). Their current requirement is
`0.2.1` up to 1.0.0, so each needs a one-line manifest edit to take 1.0.0; that is a release of its own in each repository. SwiftPasskeyServer's public
`SQLitePasskeyStore.init(path:configuration:)` takes a `SQLiteDatabase.Configuration`, which is why this package reached 1.0 first. The wrappers of the
other projects (SwiftPushHub, SwiftPush, FleetWatch, VaultMCP) are not migrated; see `project/master_plan.md`.

## Documentation

DocC: `swift package generate-documentation`. The article "Opening a database safely" covers the open sequence and the rules.
