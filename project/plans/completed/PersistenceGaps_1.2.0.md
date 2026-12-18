# Design Proposal: SwiftSQLite gaps found by BusinessMath-Persistence, and what to do about each

**SHIPPED in 1.2.0 (2026-12-18).** The original status follows.
**Status:** APPROVED 2026-12-18 by the owner ("I think we should build these, why would we rely on workarounds"), for G1 to G4 and G5.
This reverses the recommendation below to add nothing: the owner's reasoning is that a workaround lives in one store while a gap in the
shared layer reaches every dependent, which is why the package exists. Sections 13 and 14 are kept as the record of the case against.
**CORRECTION found at implementation, 2026-12-18: G2 is not a gap.** `SQL.placeholders(_:)` already exists in 1.0 and 1.1
(`project/api/SwiftSQLite.api.txt` line 130, and the doc comment on `SQL`). I read that list through `head -120` and stopped before it,
then wrote it up as missing in this proposal and in Persistence's. It is `static func placeholders(_ count: Int) -> SQL` (non-throwing;
zero or negative gives empty text), and `+` joins fragments. G2 is struck below and the `json_each` workaround is not needed. A
`SQL.joined` convenience was proposed alongside it; it is dropped as unnecessary, because `+` already composes fragments. The gaps are
G1, G3, G4 and G5.

**Decisions taken on approval (the open questions in section 16):** (1) build G1, G3 and G4 and run G5; G4 still gets its benchmark, so the
CHANGELOG states what it bought. (2) `mmap_size`: a lower value than requested, because SQLite caps it, is accepted and not an error;
the effective value is readable. (3) G1 ships the **aggregate form only**: Persistence needs no scalar, and a scalar can be added later as
a minor, whereas every symbol shipped now is frozen. (4) Simulator versions for G5: the newest installed iOS and visionOS runtimes,
recorded by version in the README.
**Template:** development-guidelines `rules/design_proposal.md` (framework 2.6.2).
**Companion:** `BusinessMath-Persistence/project/plans/proposals/SwiftSQLiteAdoption.md` (the port that surfaced these).
**Revision note:** an earlier draft did not follow the template and called gaps G1, G2 and G3 "required". They are not (section 13).

## 1. Objective

Decide, with evidence, which of four candidate additions SwiftSQLite should make for BusinessMath-Persistence's move off GRDB, and
close the one gap that is not code: platform verification. The recommendation is to add **nothing** to the 1.x API now, run the
verification, and let a measurement or a readability problem in the port justify any addition later.

**Master Plan Reference:** `project/master_plan.md`, SwiftSQLite's own plan (its 1.x API is frozen; `Stability.md` governs).

## 2. Motivation

**Current situation.** Persistence, which predates SwiftSQLite, uses GRDB. Replacing it is the portfolio's stated purpose for
SwiftSQLite ("owns those parts once"). Reading the committed API list and Persistence's 5,003 lines found five places where
Persistence uses something SwiftSQLite 1.1.0 does not provide.

**Workaround.** For each gap, either a technique inside Persistence that needs nothing from SwiftSQLite, or a SwiftSQLite addition.

**Drawback of adding.** Everything added to a 1.x release is frozen for its life, and one candidate (custom functions) is C-callback
code with manual memory, the first of its kind in the package.

## 3. Proposed Architecture

No change is recommended now. The candidates, each with the files it would touch, are kept so that a later decision is cheap:

| | Candidate | Would add | Would modify |
|---|---|---|---|
| G1 | Register SQL functions and aggregates | `SQLiteFunction.swift`, `SQLiteAggregate.swift` | `SQLiteDatabase.swift` (Configuration, open sequence) |
| ~~G2~~ | ~~Runtime-length placeholders~~ | **already exists**: `SQL.placeholders(_:)` | none |
| G3 | `cache_size` and `mmap_size` settings | none | `SQLiteDatabase.swift` (Configuration, open sequence) |
| G4 | Batch execute with one prepared statement | none | `SQLiteDatabase.swift`, `SQLiteStatement.swift` |
| G5 | iOS and visionOS verification | no code | `README.md` (Platforms) |

## 4. API Surface

Only for the candidates; none is proposed for release now.

```swift
// G1: custom functions
public protocol SQLiteAggregate {
    init()
    mutating func step(_ arguments: [SQLiteValue]) throws(SQLiteError)
    func finalize() throws(SQLiteError) -> SQLiteValue
}
public struct SQLiteFunction: Sendable, Equatable {
    public static func aggregate<A: SQLiteAggregate>(_ name: StaticString, arguments: Int, _ type: A.Type,
                                                     deterministic: Bool = true) -> SQLiteFunction
    public static func scalar(_ name: StaticString, arguments: Int, deterministic: Bool = true,
                              _ body: @escaping @Sendable ([SQLiteValue]) throws(SQLiteError) -> SQLiteValue) -> SQLiteFunction
}
// SQLiteDatabase.Configuration: public var functions: [SQLiteFunction] = []

// G2: struck. `SQL.placeholders(_:)` and `+` already exist in 1.x.

// G3: PRAGMA settings, nil by default, so no default changes
// Configuration: public var cacheSizeKiB: Int? ; public var memoryMapSize: Int?

// G4: batch
@discardableResult
public func executeBatch(_ sql: SQL, _ rows: [[any SQLiteBindable]]) throws(SQLiteError) -> ExecutionResult
```

## 5. MCP Schema

N/A. SwiftSQLite is a driver library; SQL is literal-only and the package has no tool-facing data or operation. (The template has no
"not applicable" form for this section; question 3.)

## 6. Constraints & Compliance

- **Concurrency:** every candidate stays on the `SQLiteDatabase` actor; `SQLiteFunction` is `Sendable`.
- **Literal-only SQL:** G1's name is a `StaticString`, so a function name is code and never data.
- **Typed throws:** unchanged; an error thrown in a G1 callback is reported through `sqlite3_result_error`, never a trap.
- **No new `SQLiteError` or `SQLiteValue` case** (each would be a major).
- **`Equatable`:** `Configuration` is `Sendable, Equatable`, so G1's new field requires `SQLiteFunction: Equatable`, or the conformance
  silently disappears, which is a source break. A test compiles `Configuration() == Configuration()`.

## 7. Source & API Compatibility

Each candidate is an addition or a defaulted `Configuration` field, which `Stability.md` classifies as a **minor** release. No frozen
symbol, default or on-disk behaviour changes. G3 keeps its fields `nil` so that no default changes (a changed default is a major).
**Incremental adoption:** yes; each candidate is independent.

## 8. Backend Abstraction

N/A. Not compute-intensive.

## 9. Resource Budget

N/A for G1 to G3 (no data is read or held). **G4:** `executeBatch` would hold the caller's row array (already held) and one prepared
statement; no growth beyond the caller's input. For the Persistence port, which does read data that grows, see its section 9.

## 10. Dependencies

None added. The system SQLite library remains the only thing linked; G1 would use `sqlite3_create_function_v2`, already in the library.

## 11. Test Strategy

Only if a candidate is built, test first:
- **Existing `placeholders`:** a test that an `IN (` + `placeholders(n)` + `)` list with a hostile string (`x') OR 1=1 --`) bound as a value returns no extra row; it pins the technique Persistence will rely on (check first whether one exists).
- **G1:** an aggregate over NULLs, one value, none; two groups; an error thrown in `step` surfaces as `SQLiteError` and does not trap; `Configuration` equality; run under the address sanitizer.
- **G3:** each value is set and read back; `mmap_size` read-back accepts a lower value if SQLite caps it (question 2).
- **G4:** a benchmark first, 10,000 rows through `transaction { execute }` against the same through the batch call; atomic on a mid-batch failure.
- **G5 (no code):** the 111-test suite on an iOS simulator and a visionOS simulator, and a query of `sqlite3_libversion_number()` on each OS version.

**Reference truth:** the SQLite C documentation for each function; Excel `STDEV(2,4,4,4,5,5,7,9)` = 2.138089935 for the aggregate's contract.
**Validation trace:** `placeholders(3)` = `"?, ?, ?"`; `placeholders(0)` = `""` (`IN ()` is valid in SQLite and matches nothing), both already true of 1.1.

## 12. Architecture Decision Review

- [x] `project/decisions/` is empty; no ADR to review. The 2026-12-13 owner decisions (D2, amended) are in `project/api/breakage-allowlist.txt`.
- [ ] Supersedes or amends an ADR? No.
- [x] New ADR required? Yes, one draft: **Title:** SwiftSQLite grows only on evidence. **Category:** api. **Key decision:** an addition to the frozen 1.x API needs a measurement or a failing workaround, not a convenience.

## 13. Adversarial Review

**Strongest case for a different approach:** build all four now. The port reads better with `IN (` + `placeholders(n)` + `)` than with a
JSON array, a one-statement `STDEV` is simpler than two queries, and Persistence is not the last store that will want these. Adding
them while the package is fresh and the first dependents are still moving to 1.0 is cheaper than adding them later.

**Where this design is most likely wrong:**
- "No addition is required" rests on workarounds that are **untested on the real targets**: `json_each` on the SQLite that iOS 18 and
  visionOS 2 ship, and prepare-per-call speed at 10,000 inserts a second. Both are measured in G5 and G4 before the port commits to them.
- **This proposal was wrong once already.** The first draft called G1, G2 and G3 required. Writing this section forced the question of
  whether each was avoidable: z-scores can be computed with BusinessMath's `stdDevS` over a first query and bound into the second;
  lists already have `SQL.placeholders` (which this proposal wrongly listed as missing); the cache and map
  settings are tuning, and the port can start without them. Each is a real alternative, not a hope.

**What an experienced critic would say:** "You designed four API additions, then argued yourself out of all of them; that is a week of design
for no change." We are proceeding because the register is the deliverable: it states what was checked, what is avoidable, and what would
change the answer, and it keeps an expensive and frozen decision from being made for convenience.

## 14. Alternatives Considered

**A. Add G1 to G4 now.** Advantage: shortest port SQL; fewer round trips. Disadvantage: four frozen additions, one of them manual-memory
C callbacks, for a single dependent. Why not now: each has a workaround.
**B. Add only the cheap ones (G3, G4).** No C code. Rejected on approval: G1 is the real gap.
**C. Add nothing; do G5; port against 1.1.0 (recommended).**
**D. A separate package for SQL helpers.** Rejected: placeholders and PRAGMA settings belong beside the literal-only `SQL` type they
protect, and a second package would split the contract.

## 15. Future Directions

- A function registry could return if a second store wants an aggregate that SQL cannot express.
- A statement cache could be added if prepare cost shows up in more than one dependent.
- A configurable cache and memory map could return for stores with large tables.
- iOS and visionOS verification could extend to watchOS and tvOS, which the manifest already declares.

## 16. Open Questions

1. Approve "add nothing yet; run G5 and the G4 benchmark; decide after"?
2. If G3 is ever built: should an `mmap_size` that SQLite caps below the request be an error, or accepted?
3. Does the template's MCP section need a "not applicable" form for driver libraries?
4. G5 needs simulators: which iOS and visionOS versions should be the recorded floor?

## 17. Documentation Strategy

**Documentation Type:** API Docs Only if anything is built (an addition of one to three symbols, under 50 lines of explanation, no theory).
G5 changes only the README's Platforms section and its verification record. Any release also needs the CHANGELOG, `Stability.md`, the committed
`project/api/*.api.txt`, the master plan and a session summary, per SwiftSQLite's release checklist.

---

## Proposal Review Checklist

- [x] Architecture: module placement, naming, Swift 6 concurrency; no forbidden patterns
- [x] Compatibility: minor only, no frozen symbol or default changed; alternatives with pros and cons
- [x] MCP: N/A, stated (question 3)
- [x] Backend abstraction: N/A, stated
- [x] Resource budget: N/A with reasons; G4 stated
- [x] Testing: categories, reference truth and a validation trace
- [x] Dependencies: none added
- [ ] Open questions: four, awaiting the owner
- [x] Adversarial review: counter-design, failure modes, and the critic's objection are on the page

---

## Progress (2026-12-18, branch `feat/persistence-additions`)

- **G3 done** (`cacheSizeKiB`, `memoryMapSize`), 7 tests.
- **Engine seam done** (see `EngineSeam.md`), so G1 and G4 sit behind it.
- **G1 done, aggregate form only:** `SQLiteAggregate`, `SQLiteFunction.aggregate(_:arguments:deterministic:_:)`, `Configuration.functions`; 18 tests, the full suite (160) clean under the address sanitizer, and two leak tests that fail when the release is deliberately broken. The new public surface is 2 types and 1 field (12 lines in the API inventory). The sample standard deviation test reproduces Excel's `STDEV(2,4,4,4,5,5,7,9)` = 2.138089935. The C callbacks live in `Engine/SystemSQLiteFunctions.swift`; a protocol default for `register` was dropped so an engine without function support must refuse them.
- **Open:** G4 (benchmark first), G5 (simulators), the release reconciliation (CHANGELOG, master plan, `Stability.md`, session summary) and the 1.2.0 tag.
- **G4 done, because the benchmark justified it.** A prototype first: 10,000 single-row inserts took 14.1 ms with one prepared statement against 25.3 ms with a prepare per row (three runs). The public method `executeBatch(_:_:)` is atomic outside a transaction (it opens its own) and joins the caller's inside one, and names the row on a bind error. Through the public path: 16.3 ms vs 25.3 ms (36% less), against about 176 ms for separate statements with no transaction. 13 tests. Suite now 173, clean under the address sanitizer; the gate passes at 0 and 0.
- **G5 done for what it can show, 2026-12-18.** Linux (Starscream: Ubuntu x86_64, Swift 6.4.3, SQLite 3.46.1), the iOS 27.3 simulator and the visionOS 27.3 simulator all pass the 173 tests; both simulators report SQLite 3.54.0. Not covered: the declared floors (iOS 17, visionOS 1, macOS 14), physical devices, watchOS and tvOS. The `json_each` question no longer matters (G2 was never a gap).
