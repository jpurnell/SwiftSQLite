# Design Proposal: An engine seam under SwiftSQLite, so the C library can be swapped

**SHIPPED in 1.2.0 (2026-12-18).** The original status follows.
**Status:** APPROVED 2026-12-18 for phase 1. Direction given by the owner ("use protocols and be ready to swap out C for a Swift SQLite implementation, or even Turso under it"); decision on question 1: **internal for now** ("That's fine to make it internal for now"). Phase 2 (public) is not approved. Questions 2 to 4 are taken as recommended: engines must implement every PRAGMA the actor issues; SQLite's result codes are a permanent engine requirement; G1 and G4 wait for the seam. Question 5 (Turso link check) is not done.
**Template:** development-guidelines `rules/design_proposal.md` (framework 2.6.2).
**Ordering:** this lands **before** G1 (function registration) and G4 (batch execute) in `PersistenceGaps_1.2.0.md`, because both would otherwise add more C-shaped code. G3 (cache and memory-map settings, built and green on `feat/persistence-additions`) is unaffected: it issues PRAGMAs as SQL, which is engine-neutral.

## 1. Objective

Put one protocol between SwiftSQLite's engine-independent code (the actor, `SQL`, rows, values, migrations, transactions, errors) and the code that talks to SQLite's C API, so that a different engine (a pure-Swift SQLite, or Turso's) can be supplied without touching the first group. Behaviour is unchanged for every current user.

**Master Plan Reference:** `project/master_plan.md` (1.x API frozen; `Stability.md` governs).

## 2. Motivation

**Current situation.** The C API is confined to three files, 30 distinct `sqlite3_` functions in all (counted 2026-12-18): `SQLiteStatement.swift` (170 lines, 53 references), `SQLiteDatabase.swift` (489 lines, 23), `SQLiteVersion.swift` and `SQLiteError.swift` (4 each). The actor holds an `OpaquePointer` and `SQLiteStatement` is static functions over it. Everything else, including `Backup` (which uses SQL, not the C backup API), has no C references.

**Workaround today.** None; replacing the engine means editing the actor.

**Drawbacks.** The system SQLite varies by platform (Apple's build reports a different `cache_size` default than a stock one; the finding that broke a G3 test on 2026-12-18), and a version floor is the only control. A pure-Swift or Rust engine would remove that drift, and the Swift-only stack the owner wants. G1 is about to add the package's first C callbacks; building it before the seam would put a second C-shaped surface in the actor.

## 3. Proposed Architecture

**New files (all internal in phase 1):**
- `Engine/SQLiteEngine.swift`: the protocols below.
- `Engine/SystemSQLiteEngine.swift`: the existing C implementation, moved out of `SQLiteStatement.swift` and the C parts of `SQLiteDatabase.swift`. The **only** files importing `SQLite3` or `CSwiftSQLite`.
- `Tests/.../EngineConformanceTests.swift`: the existing contract tests, parameterised by engine (section 11).
- `Tests/.../Support/RecordingEngine.swift`: a test double that proves the actor logic does not depend on C.

**Modified:** `SQLiteDatabase.swift` (holds `any SQLiteConnection`, not an `OpaquePointer`), `SQLiteVersion.swift` (the version floor becomes an engine property), `SQLiteStatement.swift` (deleted; its code moves to the system engine).

**Where the seam sits.** At the *connection*, not the statement. A statement-level seam (prepare, bind, step, column) would copy SQLite's own C shape and force every engine to expose it; a pure-Swift engine or Turso may step differently. The connection-level seam asks for what the actor needs: run a statement and report the outcome, run a statement and stream rows, run a script. The prepare, bind, step and column loop becomes the system engine's private detail.

**What stays in SwiftSQLite, engine-independent:** `SQL` (literal-only), `SQLiteValue`, `SQLiteRow`, migrations (they are SQL over `PRAGMA user_version`), transactions (`BEGIN IMMEDIATE` and friends, as SQL), `FilePermissions`, the PRAGMA configuration and its read-back (as SQL, so any engine that implements those PRAGMAs works), `backup(to:)` (SQL).

**Module placement:** unchanged (one target). Splitting out a `SwiftSQLiteEngine` module is a possible later step (section 15).

## 4. API Surface

**Phase 1 (this proposal): internal, no public symbol changes.**

```swift
/// What the actor needs from an engine. Internal in 1.x.
protocol SQLiteEngine: Sendable {
    /// The version the engine reports and its floor, replacing the C library check.
    var version: SQLiteEngineVersion { get }
    func open(_ target: SQLiteOpenTarget, access: SQLiteDatabase.Configuration.Access) throws(SQLiteError) -> any SQLiteConnection
}

/// One open connection. Used from a single actor, so it need not be Sendable.
protocol SQLiteConnection: AnyObject {
    func execute(_ sql: String, _ values: [SQLiteValue]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult
    func forEachRow(_ sql: String, _ values: [SQLiteValue], _ body: (SQLiteRow) throws(SQLiteError) -> Void) throws(SQLiteError)
    func script(_ sql: String) throws(SQLiteError)
    func close()

    // Added by G1 and G4 once the seam exists; each has a default that throws `.unsupported`-shaped `.step` so a minimal engine can skip it:
    func register(_ function: SQLiteFunction) throws(SQLiteError)
    func executeBatch(_ sql: String, _ rows: [[SQLiteValue]]) throws(SQLiteError) -> SQLiteDatabase.ExecutionResult
}
```

`SQLiteDatabase` is unchanged in its public shape. A `SQLiteDatabase` built by `init(path:configuration:)` uses `SystemSQLiteEngine`.

**Phase 2 (not now; section 16, question 1): public.**

```swift
public protocol SQLiteEngine: Sendable { /* as above, public */ }
extension SQLiteDatabase {
    public init(path: URL, engine: some SQLiteEngine, configuration: Configuration = Configuration()) throws(SQLiteError)
}
```

## 5. MCP Schema

N/A. A driver-library internal; no tool-facing data or operation. (The template has no "not applicable" form for this section; flagged in the companion proposal, question 3.)

## 6. Constraints & Compliance

- **Concurrency:** the engine and its connection are owned by the `SQLiteDatabase` actor; the connection is a non-Sendable class used from one isolation domain. The current `nonisolated(unsafe)` handle, with its `// Justification:` comment, goes away if the connection is an actor-isolated property: a net removal of one suppression.
- **Typed throws:** every protocol method throws `SQLiteError`, so an engine cannot leak its own error type.
- **No behaviour change:** SQL is still literal-only; the PRAGMA read-back, 0600 file mode, version floor and busy retry stay in engine-independent code or move unchanged.
- **Contract for engines (the real constraint):** an engine must report errors in **SQLite's result-code vocabulary**. `SQLiteError.step(code:)`, `.cannotOpen(code:)`, `.constraint(extendedCode:)` and `resultCode` are frozen, and callers switch on those numbers. A Swift engine must map its failures to the same numbers (`SQLITE_BUSY` = 5, `SQLITE_CONSTRAINT` = 19, and so on). This is stated in the protocol's documentation and enforced by the conformance suite.

## 7. Source & API Compatibility

**Phase 1: no break, and no public symbol added**, so it is a patch-compatible refactor shipped inside 1.2.0. The committed API list `project/api/*.api.txt` must not change, and `scripts/check-api.sh` is the check.

**Phase 2 would be a minor** (a new protocol and a new initializer), not a major, *provided* nothing in the existing public contract is altered. The one place an engine can disturb the frozen contract is `SQLiteError`'s numeric codes, handled above. The owner's phrase "as clean a potential break as possible" is met by this: the seam is internal now, so the first public engine can be designed from a second implementation instead of guessed from one, and nothing frozen is spent.

**Incremental adoption:** yes; the refactor is one commit series with the suite green at each step.

## 8. Backend Abstraction

This *is* the backend abstraction, for the storage engine rather than compute. Backends: `SystemSQLiteEngine` (today). Candidates, none built: a pure-Swift engine; Turso. Selection is by the initializer, with no runtime auto-detection and no `#if` in callers.

## 9. Resource Budget

**N/A with a reason:** the seam adds one existential method call per statement and holds no data. Measured by the benchmark in section 11: a regression above **2%** on 10,000 single-row inserts through `execute` fails the refactor. At rest and peak memory are unchanged (the connection replaces an `OpaquePointer` with a class instance of a few words).

## 10. Dependencies

None added. `SQLite3` and `CSwiftSQLite` imports are confined to `SystemSQLiteEngine.swift`, which `scripts/check-api.sh` (check 3: no public declaration names a system SQLite type) already guards.

## 11. Test Strategy

**Behaviour-preserving, so the existing suite is the first test:** the 111 current tests pass unchanged after each step, with no assertion edited. Any needed edit means the seam changed behaviour.

**New tests:**
- *Conformance suite:* `EngineConformanceTests` is the contract tests (open, transactions, constraints, busy, read-only, version floor, migrations, streaming) parameterised over `any SQLiteEngine`. Today it runs against the system engine only; a future engine passes or fails it. It is the definition of "an engine".
- *Seam proof:* `RecordingEngine`, a test double that records calls and returns canned results, drives the actor through open, transaction and error paths with no SQLite. If the actor still needs a C symbol it will not compile; if it makes an unexpected call the test fails. This is the check that the seam is not C-shaped.
- *Error vocabulary:* the engine returns result code 5 for a busy file and 19 for a constraint; the actor surfaces `.busy` and `.constraint(extendedCode:)`.
- *Performance:* the 10,000-insert benchmark, before and after, on the same machine.

**Reference truth:** the existing suite and the SQLite result-code documentation (numbers are SQLite's own, so a Swift engine is judged against them).
**Validation trace (required):** open an in-memory database, `CREATE TABLE t(a)`, `INSERT 1`, query `SELECT a FROM t` → `[1]`, once through `SystemSQLiteEngine` and once through `RecordingEngine` configured to return a row of `[.integer(1)]`; the actor's output is `[1]` in both.

## 12. Architecture Decision Review

- [x] `project/decisions/` is empty; nothing to supersede or amend.
- [x] New ADR required: **ADR-004** (numbering continues the companion proposal's ADR-001 to 003 in Persistence; SwiftSQLite's own log starts here). **Title:** SwiftSQLite talks to its engine through an internal connection protocol. **Category:** architecture. **Key decision:** C imports live in one file; the seam is connection-level, not statement-level; the protocol stays internal until a second engine exists.

## 13. Adversarial Review

**Strongest case for a different approach:** do not build the seam. A protocol designed from a single implementation is usually wrong, and nothing needs it today. Turso also ships a SQLite-compatible C library; if it is complete enough, swapping it in means changing which system library the shim links, with **no Swift change at all**. A pure-Swift SQLite, if one ever exists, is a years-long project that this package is not on the critical path for. The refactor risks the working 1.x contract to prepare for engines that do not exist.

**Where this design is most likely wrong:**
- **The seam is drawn at the wrong level.** A connection-level protocol (execute, stream, script) is my guess at what a Swift engine can offer. If an engine can only expose prepared statements, or streams differently, the protocol changes. This is exactly why it stays internal in phase 1.
- **PRAGMAs are an engine feature.** The actor issues `PRAGMA journal_mode`, `synchronous`, `foreign_keys`, `cache_size` and reads them back. An engine that lacks one fails at open. That is arguably correct (fail closed) but it narrows which engines qualify.
- **Error codes may not map one-to-one.** Rust or Swift engines have their own failure modes; forcing them into SQLite's numbers can lose information or invent codes.
- **Turso's compatibility is unverified.** I have not checked whether its C API is complete enough to link in place of SQLite; the claim above is from memory and should be tested before it is relied on.
- **The 111 tests are only a conformance suite for what they cover.** They test this package's contract, not SQLite's behaviour, so a Swift engine passing them proves less than it appears to.

**What an experienced critic would say:** "You are adding indirection to a frozen library for a hypothetical backend, and the cheap version of your goal, linking a different SQLite-compatible library, needs no protocol." The response: the refactor is small (about 220 lines move; the public API list must not change, and a mechanical check enforces it), it removes the package's one `nonisolated(unsafe)`, it gives G1 a clean home before more C-shaped code lands, and the conformance suite has value on its own. If the link-level swap turns out to work for Turso, the seam still costs nothing the owner notices; if it does not, the seam is what makes a Swift engine possible.

## 14. Alternatives Considered

**A. No seam; swap at link level.** Advantage: zero Swift change; works if Turso (or another) exposes the same C symbols. Disadvantage: does not help a pure-Swift engine, which has no C symbols; ties the package to the C ABI forever. Not chosen as the only plan; remains a valid way to *use* a C-compatible engine.
**B. Statement-level protocol (prepare, bind, step, column).** Advantage: the smallest diff, a near mechanical lift of `SQLiteStatement`. Disadvantage: copies SQLite's C shape into the abstraction, so every engine must emulate a stepping cursor. Rejected.
**C. Connection-level internal protocol (this proposal).**
**D. Connection-level public protocol now.** Advantage: lets others supply engines at once. Disadvantage: freezes a design inferred from one implementation, in a package whose API is frozen. Deferred to phase 2.
**E. Compile-time engine selection (`#if` or a package trait).** Disadvantage: forks the build and the tests; no runtime test of two engines side by side. Rejected.

## 15. Future Directions

- A public `SQLiteEngine` and an engine-taking initializer could follow once a second engine exists (phase 2, a minor).
- The engine protocol could move to its own module (`SwiftSQLiteEngine`) so an engine package depends on the protocol and not on the driver.
- A pure-Swift or Turso-backed engine could be built as its own package against the conformance suite.
- The conformance suite could be published through `SwiftSQLiteTesting` for engine authors.

## 16. Open Questions

1. **Public or internal?** Recommendation: internal in 1.2.0, public after a second engine proves the shape. The alternative is to publish now and accept that the protocol may need a major version to correct.
2. Should an engine be required to implement every PRAGMA the actor issues, or may the actor skip those a engine reports unsupported (reducing safety)? Recommendation: required; fail closed.
3. Is the result-code vocabulary (SQLite's numbers) an acceptable permanent requirement on engines?
4. Should G1 and G4 wait for this (recommended), or ship first and be moved behind the seam afterwards?
5. Is a quick check of whether Turso's C API can be linked in place of system SQLite worth doing now, since it decides how urgent the protocol is?

## 17. Documentation Strategy

**Documentation Type:** API docs only for phase 1: nothing public changes, so the only documentation is the internal protocol's doc comments (the engine contract, including the result-code requirement) and an ADR. Phase 2 would need a narrative article ("Writing an engine"). Complexity check: touches 3+ files (yes), explanation over 50 lines (the engine contract, yes, as an internal doc), needs background (no). CHANGELOG notes "internal refactor, no public change"; the master plan and a session summary are updated per SwiftSQLite's release checklist.

---

## Proposal Review Checklist

- [x] Architecture: module placement, naming, Swift 6 concurrency, no forbidden patterns (removes one `nonisolated(unsafe)`)
- [x] Compatibility: phase 1 changes no public symbol, checked by `scripts/check-api.sh`; phase 2 is a minor
- [x] Alternatives: five, with pros and cons
- [x] MCP: N/A, stated
- [x] Backend abstraction: this is the abstraction; selection by initializer
- [x] Resource budget: N/A with a reason and a 2% regression bar
- [x] Testing: existing suite unchanged, a conformance suite, a seam-proof double, a benchmark, a validation trace
- [x] Dependencies: none added; C imports confined to one file
- [ ] Open questions: five, awaiting the owner
- [x] Adversarial review: counter-design, failure modes and the critic's objection on the page

---

## Result of phase 1 (2026-12-18, on branch `feat/persistence-additions`, uncommitted when written)

- **Behaviour:** the 129 existing tests pass with no assertion edited; with the 10 seam tests, the 7 cache-setting tests and the benchmark, 140 in 19 suites. The quality gate passes at 0 errors and 0 warnings.
- **Public API:** `scripts/check-api.sh` shows only the two G3 additions (`cacheSizeKiB`, `memoryMapSize`) and nothing from the seam.
- **Confinement:** `SystemSQLiteEngine.swift` is the only file importing `SQLite3` or `CSwiftSQLite`.
- **Performance, against 1.1.0:** +1.4% on single-statement inserts, +1.1% on one-transaction inserts, over three alternating runs each; inside the 2% bar and inside the run-to-run spread (one first pair read +2.4% on the 25 ms figure, then 0.0% and +0.4%).
- **Not done:** the Turso link check (question 5); Linux has not been built with the refactor (the `CSwiftSQLite` import path is unchanged but unexercised here); the conformance suite is not yet parameterised over engines (there is one engine, so the existing suite is it).
