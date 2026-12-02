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
- **Platforms:** macOS 14, iOS 17, watchOS 10, tvOS 17, visionOS 1; Linux written, UNVERIFIED
- **Dependencies:** none at runtime (system SQLite: `SQLite3` on Apple, the `CSwiftSQLite` system library on Linux); `swift-docc-plugin` for documentation only

### Module Structure

```
Sources/SwiftSQLite/           SQLiteDatabase (actor), SQL, SQLiteValue, SQLiteRow, SQLiteMigration, SQLiteError, SQLiteVersion, file permissions
Sources/CSwiftSQLite/          system-library target, linked on Linux only
Sources/SwiftSQLiteTesting/    TemporaryDatabase, BusyLock, corrupt-file helpers (test targets only)
Tests/SwiftSQLiteTests/        contract suite, fault injection, permissions, migrations
```

### Key Types

| Type | Purpose |
|------|---------|
| `SQLiteDatabase` | The actor that owns the connection: execute, query, transaction, migrate |
| `SQL` | Statement text that can only be a literal |
| `SQLiteRow` / `SQLiteValue` | Typed rows copied out of the statement; the five storage classes |
| `SQLiteMigration` | One numbered schema step, applied on `PRAGMA user_version` |
| `SQLiteError` | The single typed error |
| `SQLiteVersion` | The minimum-version floor and its check |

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
5. **Confirmed by the owner 2026-11-09 ("3.43.0 is fine for now").** Minimum SQLite version 3.43.0, one constant, checked at open before anything is created. It is the highest floor the macOS 14 / iOS 17 system library is believed to meet; a deployment that controls its library raises it via `Configuration.minimumVersion`. The owner asked for "very recent"; the tension with the OS floors is recorded in the CHANGELOG.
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
- [ ] Linux: written but UNVERIFIED (no Linux run has been made)
- [ ] macOS 14 / iOS 17 system SQLite version: UNVERIFIED (floor chosen from recollection, see CHANGELOG)

### What's Next
- [ ] Linux CI (a Swift 6.2 container with `libsqlite3-dev`); host to be decided
- [ ] Migrate the portfolio's wrappers, SwiftDiagnosticsHub first, VaultMCP last (separate work in each repository)
- [ ] ADR for the shared wrapper; `shared_packages.md` entry at first release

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
- [x] 0.1.0 content (unreleased)

### Phase 2: Adoption
- [ ] SwiftDiagnosticsHub, SwiftPushHub, SwiftPush, FleetWatch, VaultMCP, optionally swift-oauth

### Future
- A reader pool under WAL for read-heavy servers
- `RETURNING` and a Codable JSON-column helper
- Online backup and an integrity-check health probe
- FTS5 convenience if a second project needs search

---

**Last Updated:** 2026-12-02 (0.2.1 released: journal-mode setup retries on `busy` until the busy timeout, found by the SwiftMCPServer session, red first; 0.2.0 released: `backup(to:)` added, red first; Linux verified on Ubuntu x86_64 / Swift 6.4.3 / SQLite 3.46.1; README corrected: SwiftDiagnosticsHub and SwiftEnrollment had adopted the package, and it said none had) / 2026-11-09 (released as 0.1.0, GitHub repository created; initial fill from the approved proposal, reconciled against the 0.1.0 code: core, migrations, testing product and docs shipped; Linux and the macOS 14 system SQLite version remain UNVERIFIED)
