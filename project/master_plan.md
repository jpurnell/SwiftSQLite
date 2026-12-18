# SwiftSQLite Master Plan

**Purpose:** Source of truth for project vision, architecture, and goals.

---

## Project Overview

### Mission
One shared, dependency-free Swift 6 wrapper over the system SQLite library. It owns the parts every portfolio store re-implemented (safe open, owner-only file, busy timeout, bound statements, typed rows, transactions, versioned migrations, a typed error) so domain stores keep only their SQL and mapping. Approved design: `project/plans/proposals/SwiftSQLite.md`, decisions of 2026-11-09.

### Target Users
- The owner's server packages (SwiftDiagnosticsHub, SwiftPushHub, SwiftPush, FleetWatch, VaultMCP) and any future app-side store.
- Test code in those packages, through the `SwiftSQLiteTesting` product.

### Key Differentiators
- Literal-only `SQL`: a value cannot be spliced into a statement.
- Owner-only file from creation, parent directories 0700, WAL with `synchronous = FULL`, a busy timeout and a minimum-SQLite-version floor by default.
- No third-party dependency (GRDB and SQLite.swift were considered and rejected for these servers; see the proposal, section 14).

---

## Architecture

### Technology Stack
- **Language:** Swift 6.2+
- **Build System:** Swift Package Manager
- **Testing:** Swift Testing framework
- **Concurrency:** Swift 6 strict concurrency throughout
- **Tools version:** swift-tools-version 6.2 (the oldest manifest every host in the portfolio resolves)
- **Platforms:** macOS 14, iOS 17, watchOS 10, tvOS 17, visionOS 1; verified: macOS, Linux (Ubuntu x86_64) and the iOS 27.3 and visionOS 27.3 simulators (2026-12-18); the floors, physical devices, watchOS and tvOS not run
- **Dependencies:** none at runtime (system SQLite: `SQLite3` on Apple, the `CSwiftSQLite` system library on Linux); `swift-docc-plugin` for documentation only

### Module Structure

```
Sources/SwiftSQLite/           SQLiteDatabase (actor), SQL, SQLiteValue, SQLiteRow, SQLiteMigration, SQLiteError, SQLiteVersion, SQLiteFunction, file permissions
Sources/SwiftSQLite/Engine/    the internal engine seam: SQLiteEngine and SQLiteConnection protocols, SystemSQLiteEngine (the only file importing SQLite3 / CSwiftSQLite), SystemSQLiteFunctions (the C callbacks)
Sources/CSwiftSQLite/          system-library target, linked on Linux only
Sources/SwiftSQLiteTesting/    TemporaryDatabase, BusyLock, corrupt-file helpers (test targets only)
Tests/SwiftSQLiteTests/        contract suite, fault injection, permissions, migrations, backup, concurrent open, public contract, manifest policy, format pins
project/api/                   committed public symbol lists and the breakage allowlist (scripts/check-api.sh)
```

### Key Types

| Type | Purpose |
|------|---------|
| `SQLiteDatabase` | The actor that owns the connection: execute, query, transaction, migrate |
| `SQL` | Statement text that can only be a literal |
| `SQLiteRow` / `SQLiteValue` | Typed rows copied out of the statement; the five storage classes |
| `SQLiteMigration` | One numbered schema step, applied on `PRAGMA user_version` |
| `SQLiteError` | The single typed error |
| `SQLiteVersion` | The minimum-version floor, the linked version and its check (all public) |
| `SQLiteAggregate` / `SQLiteFunction` | A custom aggregate registered through `Configuration.functions` and called from SQL (1.2.0) |
| `SQLiteEngine` / `SQLiteConnection` | Internal protocols: what executes SQL, so the system SQLite could be swapped for another engine (1.2.0) |
| `SQLiteDatabase.backup(to:)` | A consistent copy into a private directory, linked into place; never overwrites |
| `SwiftSQLiteTesting` | `TemporaryDatabase`, `BusyLock`, `CorruptFile`, `migrate(_:upTo:)`; frozen with the library |

### Data Flow

```
caller -> `SQL` literal + `[any SQLiteBindable]` -> prepared and bound statement -> step to `SQLITE_DONE` -> `[SQLiteRow]` (copied) -> caller's mapping
```

---

## Core Architectural Decisions

1. One actor per connection, `FULLMUTEX`; the handle never leaves the actor.
2. Literal-only SQL; no query builder, no ORM, no observation (the line that keeps this from becoming a worse GRDB).
3. WAL + `synchronous = FULL` by default; a rebuildable cache may opt into `.normal`.
4. Times: INTEGER milliseconds since the epoch by default; REAL seconds is an explicit choice. A date that does not fit throws.
5. **Confirmed by the owner 2026-11-09 ("3.43.0 is fine for now").** Minimum SQLite version 3.43.0, one constant, checked at open before anything is created. It was chosen from recollection as a floor the macOS 14 / iOS 17 system library would meet; that is unverified, and the floor was verified only on current macOS and Ubuntu (3.46.1); a deployment that controls its library raises it via `Configuration.minimumVersion`. The owner asked for "very recent"; the tension with the OS floors is recorded in the CHANGELOG.
6. The single `nonisolated(unsafe)` handle stays because isolated deinit needs macOS 15.4 (tried, does not compile at the macOS 14 floor).
7. No store protocol in this package: domain protocols and their in-memory twins stay in the domain packages.

---

## Current Status

### What's Working
- [x] SwiftSQLite
- [x] SwiftSQLiteTesting
- [x] SwiftSQLite design approved (2026-11-09)
- [x] Value types, literal-only SQL, time helpers, version floor
- [x] SQLiteDatabase, typed rows, transactions, migrations, file permissions, read-only mode
- [x] Fault-injection tests (busy, corrupt, truncated step), permissions tests, migration tests
- [x] SwiftSQLiteTesting product
- [x] `backup(to:)`, the concurrent-first-open fix (0.2.0, 0.2.1)
- [x] Linux verified on Ubuntu x86_64, Swift 6.4.3, SQLite 3.46.1 (2026-12-02; again at 1.0.0, 111 tests, 2026-12-13)
- [x] 1.2.0 (2026-12-18): what BusinessMath-Persistence needs to leave GRDB. `Configuration.cacheSizeKiB` / `memoryMapSize`, custom aggregates (`SQLiteAggregate`, `SQLiteFunction`, `Configuration.functions`), `executeBatch` (benchmarked first: 16.3 ms vs 25.3 ms for 10,000 inserts), and an internal engine seam with the C code confined to `Engine/`. 173 tests, address-sanitizer clean. Plans: `project/plans/completed/PersistenceGaps_1.2.0.md`, `EngineSeam.md`
- [x] iOS 27.3 and visionOS 27.3 simulators and Linux rerun, all 173 tests (2026-12-18); SQLite 3.54.0 on both simulators
- [x] 1.1.0 (2026-12-17): additive `forEachRow` and `readTransaction` (for SwiftGraphEngine's streaming segment builder), 122 tests
- [x] 1.0.0 (2026-12-13): API frozen on purpose (`project/api/`, `scripts/check-api.sh`, DocC "Stability"), `SQLIdentifier` and `ExecutionResult.init` made internal, closed-enum, manifest-policy and format-pin tests, fixtures written by 0.2.1
- [ ] macOS 14 / iOS 17 system SQLite version: UNVERIFIED (floor chosen from recollection, see CHANGELOG); the docs say so and claim nothing
- [ ] The declared floors (iOS 17, visionOS 1, macOS 14), physical devices, watchOS and tvOS: not run

### What's Next
- [ ] The BusinessMath-Persistence port from GRDB onto 1.2.0 (its proposal is in that repository; not started)
- [ ] Engine seam phase 2: a public engine protocol, only after a second engine exists. Check first whether Turso's C API can be linked in place of system SQLite, which would need no protocol (not checked)
- [ ] A scalar function form, as a minor release, if a store needs one
- [ ] Repin the four dependents to 1.0.0 (each in its own release: SwiftEnrollment 1.0.1, SwiftPasskeyServer, SwiftMCPServer, SwiftDiagnosticsHub; a `from: "0.2.1"` requirement cannot reach 1.0.0)
- [ ] Linux CI (a Swift 6.2 container with `libsqlite3-dev`); host to be decided. Linux is run by hand on Starscream until then
- [ ] Migrate the other portfolio wrappers (SwiftPushHub, SwiftPush, FleetWatch, VaultMCP; separate work in each repository)
- [ ] ADR for the shared wrapper; `shared_packages.md` entry

---

## Quality Standards

### Code Quality
- All code follows `coding_rules.md`
- TDD: failing tests before implementation
- Documentation for all public APIs
- No warnings in build output
- Quality gate: 0 errors, 0 warnings before every commit

### Documentation Quality
- DocC comments for all public functions
- Usage examples in documentation
- Articles for complex topics

---

## Collaboration Principles

### AI as Sparring Partner, Not Oracle

AI proposes; the human interrogates. High AI confidence triggers harder questions, not faster acceptance.

- **Interrogate confident outputs.** When the AI states something with certainty, ask for the counterargument before accepting.
- **Demand counterarguments.** Before locking in an approach, require an explicit case for the strongest alternative.
- **Sit with discomfort.** Resist the pull to take the first plausible answer.

This principle is operationalized in the **Adversarial Review** step of `design_proposal.md`.

---

## Roadmap

### Phase 1: The package
- [x] 0.1.0 (2026-11-09), 0.2.0 and 0.2.1 (2026-12-02)
- [x] 1.0.0 (2026-12-13), approved plan: `project/plans/upcoming/OneZeroOnePager.md`
- [x] 1.2.0 (2026-12-18): the Persistence additions and the engine seam

### Phase 2: Adoption
- [x] ~~SwiftDiagnosticsHub~~ has adopted it, and so have SwiftEnrollment, SwiftPasskeyServer and SwiftMCPServer, which this list did not name (their manifests, read 2026-12-13; all four still require 0.2.1 up to 1.0.0)
- [ ] SwiftPushHub, SwiftPush, FleetWatch, VaultMCP, optionally swift-oauth (not started)

### Future
- A reader pool under WAL for read-heavy servers
- ~~Custom functions~~ shipped in 1.2.0 as aggregates only. The plan had left them out until a store needed one (BusinessMath-Persistence's sample standard deviation); a scalar form is still open.
- `RETURNING` and a Codable JSON-column helper
- ~~Online backup and an integrity-check health probe~~ shipped: `backup(to:)` (0.2.0) and `integrityCheck()` are public API in 1.0.0.
- FTS5 convenience if a second project needs search

---

**Last Updated:** 2026-12-18 (1.2.0 released: G1 aggregates, G3 cache and map settings, G4 `executeBatch`, the internal engine seam; Linux rerun and iOS and visionOS simulators run, 173 tests; Stability, README, the platform lines, the module table and the roadmap reconciled; the "iOS never built" statements replaced with what was run, and the floors, devices, watchOS and tvOS left UNVERIFIED) / 2026-12-17 (1.1.0 released: `forEachRow` and `readTransaction` added, changelog link and README status reconciled) / 2026-12-13 (1.0.0: docs reconciled against the code: the Linux "UNVERIFIED" lines and "0.1.0 content (unreleased)" replaced with what was run, the Key Types and Current Status updated for `backup(to:)`, the API freeze, the test products and the repin work, shipped roadmap items struck through, the macOS 14 SQLite version left UNVERIFIED and not claimed) / 2026-12-02 (0.2.1 released: journal-mode setup retries on `busy` until the busy timeout, found by the SwiftMCPServer session, red first; 0.2.0 released: `backup(to:)` added, red first; Linux verified on Ubuntu x86_64 / Swift 6.4.3 / SQLite 3.46.1; README corrected: SwiftDiagnosticsHub and SwiftEnrollment had adopted the package, and it said none had) / 2026-11-09 (released as 0.1.0, GitHub repository created; initial fill from the approved proposal, reconciled against the 0.1.0 code: core, migrations, testing product and docs shipped; Linux and the macOS 14 system SQLite version remain UNVERIFIED)
