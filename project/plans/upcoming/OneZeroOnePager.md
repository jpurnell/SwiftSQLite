# SwiftSQLite 1.0: one-pager

**Status:** Approved by the owner, 2026-12-13. The freeze list is approved as drafted; D1 to D7 are at their defaults except D2, which is amended (below).

## Owner decisions, 2026-12-13

- **Freeze list:** approved as drafted.
- **D1** `SQLiteError` is closed (a new case is a major): approved.
- **D2 (amended):** internalize ONLY `SQLIdentifier` (its `SQLiteError.invalidIdentifier` case stays, because SwiftDiagnosticsHub switches on it) and `SQLiteDatabase.ExecutionResult.init(changes:lastInsertRowID:)`. The whole `SQLiteVersion` API stays public, including `check(libraryVersion:minimum:)`, `dotted(_:)`, `libraryVersionNumber` and `minimumSupported`, because the owner wants the SQLite version available. Everything else the table says to keep is kept.
- **D3** new `Configuration` enum cases are a minor: approved.
- **D4** raising the swift-tools-version is a minor if every host still resolves it: approved.
- **D5** `SwiftSQLiteTesting` is frozen on the same terms: approved.
- **D6** only macOS and Linux are claimed as verified: approved.
- **D7** straight to 1.0.0: approved.
- **macOS 14 / iOS 17 system SQLite version (open item 1 below):** stays UNVERIFIED. The README, CHANGELOG and Stability article say that Apple platforms use the system SQLite and that the 3.43.0 floor was verified on current macOS and on Ubuntu (SQLite 3.46.1); they do not claim macOS 14. No iOS, watchOS, tvOS or visionOS claim.
- **README rule:** the pre-push gate reads a README snippet such as `from: "1.0.0"` as this package's own advertised version, so the README says "version 1.0.0 or later" instead.
**Parent:** `development-guidelines-project/plans/proposals/ShippedBarAndReleaseTrain.md` (section 4 bar, section 8 gates, section 12 test plan, section 19 item 20 for Linux). SwiftSQLite is not in that document's package table; this page adds it as a tier P prerequisite (it is a library whose public types appear in another 1.0's public signature).
**Why now:** the owner decided 2026-12-13 to take SwiftSQLite to 1.0.0 first, so that SwiftPasskeyServer 1.0.0 can keep `SQLitePasskeyStore.init(path:configuration:)` with its `SQLiteDatabase.Configuration` parameter (train rule 6 forbids a 0.x type in a public signature).
Paths are under `Tools/`. **UNVERIFIED** marks anything not confirmed in a file or a command. Written from files; the only commands run were `git fetch --tags origin`, `swift build` and `swift test` once. No gate was run.

## Where it stands

- Latest tag `0.2.1` (commit `4e9a5d7`, 2026-12-02, annotated). Tags 0.1.0, 0.2.0, 0.2.1. `main` is 0 commits ahead of 0.2.1 and equals `origin/main`. One untracked file, `Package.resolved` (left alone, as instructed). Remote `git@github.com:jpurnell/SwiftSQLite.git`, a **public** repository.
- Tests, run 2026-12-13 on macOS arm64, Swift 6.4.3 (`~/.swiftly`): `swift build` clean (44 s), `swift test`: **90 tests in 12 suites, all passed** (4.1 s). The CHANGELOG says 90 on macOS and Linux for 0.2.1 (its 0.2.0 entry says 89).
- Source: 10 files, 1,262 lines in `Sources/SwiftSQLite`; 4 files in `SwiftSQLiteTesting`; 12 test files. Two library products (`SwiftSQLite`, `SwiftSQLiteTesting`); `CSwiftSQLite` is a system-library target, not a product. No runtime dependency (`swift-docc-plugin` only for docs). swift-tools-version 6.2. Platforms macOS 14, iOS 17, watchOS 10, tvOS 17, visionOS 1.
- Real consumers (origin/main manifests, read 2026-12-13): SwiftEnrollment (`from: "0.2.1"`), SwiftPasskeyServer (`from: "0.2.1"`), SwiftMCPServer (`from: "0.2.1"`), SwiftDiagnosticsHub (`.upToNextMinor(from: "0.2.1")`). SwiftScheduler mentions it in a scaffold comment only. No other manifest under `Swift/` declares it (grep over the working trees). The master plan's "Phase 2" list (SwiftPushHub, SwiftPush, FleetWatch, VaultMCP, swift-oauth) has not happened.
- Breaking-change rate: none. Three releases, all additive or fixes (0.2.0 `backup(to:)`, 0.2.1 a first-open `busy` fix found by SwiftMCPServer).
- No `.github` CI. Local hooks (`.githooks`) run the gate. The CHANGELOG has no link-reference definitions. The README contradicts itself (Linux "verified" in the status paragraph, "unverified" in Platforms; a stale adoption table; "SwiftPasskeyServer's SQLite store (0.13.0) is the next"). The master plan still says Linux UNVERIFIED and "0.1.0 content (unreleased)".
- Quality gate last result for 0.2.1: UNVERIFIED (not run today).

## What 1.0 promises

Frozen by type. "Users" are the four dependents' `Sources` and `Tests` on origin/main (grep, read-only). A type is "in" if a dependent uses it or it is the necessary shape of a used API.

| Type or symbol | Used by | In 1.0? Reason |
|---|---|---|
| `SQLiteDatabase` (actor): `init(path:configuration:)`, `execute`, `query` (rows and mapped), `first`, `transaction`, `executeScript`, `close`, `userVersion`, `columnNames(table:)` | all four | In. The package. |
| `SQLiteDatabase.Configuration` and `Access`, `Journal`, `Synchronous`, `defaultBusyTimeout` | SwiftPasskeyServer (public parameter), the other three internally | In. This is the type the 1.0 is for. Each knob has a user except `directoryMode`, `foreignKeys` (below). |
| `SQLiteDatabase.ExecutionResult` | SwiftDiagnosticsHub (`lastInsertRowID`) | In (output type). Its public `init` has no user: see candidates. |
| `SQLiteDatabase.backup(to:fileMode:directoryMode:)` | SwiftPasskeyServer | In. |
| `migrate(_:)`, `userVersion()`, `SQLiteMigration` (both inits, `version`, `name`) | all four | In, with the `user_version` contract below. |
| `SQLiteRow` readers by index and by name (`integer`, `int`, `real`, `text`, `blob`, `bool`, `date`, `isNull`, `optional`) | all four | In. `real` has no external user but is the obvious partner of the rest. |
| `SQLiteError` (all 20 cases, `resultCode`, `description`) | all four. SwiftDiagnosticsHub switches over it **without `default`**, naming all 20 cases; SwiftMCPServer matches `.schemaTooNew` | In, and frozen as a **closed** enum. See hazards: a new case is a major. |
| `SQL`, `SQL.placeholders`, `+` | SwiftDiagnosticsHub (`+`), SwiftMCPServer (`placeholders`); literals everywhere | In. The literal-only rule is the package's reason to exist. |
| `SQLiteBindable` (one requirement) and its conformances (`Int`, `Int64`, `Bool`, `Double`, `String`, `[UInt8]`, `SQLiteValue`, `Optional`, `Date`) | SwiftDiagnosticsHub (`[any SQLiteBindable]`) | In. No outside conformer exists, so a new requirement would break only hypothetical ones, but it is still a major. |
| `SQLiteValue` (five cases) | none directly | In. It is the return type of the protocol requirement, and SQLite has exactly five storage classes, so the enum cannot grow. |
| `SQLiteVersion.minimumSupported` | SwiftDiagnosticsHub tests | In. The 3.43.0 floor value is part of the promise. |
| `SwiftSQLiteTesting`: `BusyLock`, `CorruptFile`, `migrate(_:upTo:)` | SwiftEnrollment, SwiftPasskeyServer tests | In (test support; see decision D5). |

### Public symbols with no user outside this repository (candidates to make `internal` before the freeze)

Principle: adding a public symbol later is a minor; removing one is a major. A symbol with no user and no named adopter costs nothing to hold back and costs a major to retract. Counter-principle: a symbol held back is a symbol the next adopter has to ask for.

| Symbol | Evidence | Pro of internal | Con of internal | Recommendation |
|---|---|---|---|---|
| `SQLIdentifier` | Used by nothing, not even inside `Sources`. No API accepts it. Only its own test uses it. | Shrinks the freeze. It cannot be used for anything today, so freezing it freezes a promise with no content. | The `invalidIdentifier` error case is named by SwiftDiagnosticsHub's exhaustive switch, so that **case must stay** (removing it breaks a dependent). A type that throws a frozen case would be orphaned. The DocC topics list mentions it. | **Internal, keep the error case** (documented as reserved) or delete the type and keep the case. Owner decides (D2). |
| `SQLiteTimeStorage`, `Date.sqliteSeconds()`, `Date.init(sqliteSeconds:)`, `Date.sqliteValue(as:)`, the `as:` parameter of `SQLiteRow.date` | No user. Built for FleetWatch's REAL seconds, which has not adopted. | Four public surfaces fewer. | It is the documented opt-out of the default time storage; internal removes the only way to read an existing REAL column. FleetWatch is on the plan. | **Keep.** A named adopter exists. Revisit if FleetWatch is dropped. |
| `SQLiteDatabase.ExecutionResult.init(changes:lastInsertRowID:)` | Output type; only the package builds it. | Costs nothing, nobody constructs one. | Tests of a dependent cannot fabricate one (nobody does). | **Internal.** Safe, small. |
| `SQLiteRow.init(columnNames:values:)`, `columnNames`, `values` | No user. | A caller cannot forge a row. | A dependent's test cannot build a row for a mapper unit test. | **Keep** `columnNames`/`values` (read-only, harmless); init: internal is acceptable. Low value either way. |
| `SQLiteError.resultCode` | No user. | One fewer promise about SQLite codes. | It is the one place a caller can reach a SQLite result code (e.g. `SQLITE_CONSTRAINT_UNIQUE`). | **Keep.** |
| `SQLiteVersion.check(libraryVersion:minimum:)`, `dotted(_:)`, `libraryVersionNumber` | No user (SwiftDiagnosticsHub passes `minimumVersion` through `Configuration`). | Three fewer promises; the check takes an injected version, which exists for tests. | A deployment that wants to log the linked version has no other way. | **Internal** `check` (test seam); **keep** `libraryVersionNumber` and `dotted`. |
| `integrityCheck()` | No user. Documented in `backup(to:)`. | Fewer. | Obvious health probe; on the roadmap. | **Keep.** |
| `SQLiteDatabase.inMemory(configuration:)` | No dependent uses it. | | Every dependent test would want it. | **Keep.** |
| `SwiftSQLiteTesting.TemporaryDatabase`, `openAnother` | No dependent uses it (they use `BusyLock`, `CorruptFile`, `migrate(upTo:)`). | | It is the product's headline helper. | **Keep.** |
| `Configuration.directoryMode`, `foreignKeys`, `Journal.delete`, `Journal.wal` (default) | No explicit use. | | They are knobs of the documented open sequence. | **Keep.** |

Not frozen: `SQLiteStatement`, `FilePermissions`, `SQLiteResultCode`, `SQL.init(trusted:)`, `CSwiftSQLite` (all internal today, verified by grep: no `public` on them), the DocC wording, the `SQLiteError.description` text, and the exact text of SQLite's messages.

Behaviour frozen with the types: literal-only SQL; `Int` bound as 64-bit; a `Date` that does not fit throws; a step that fails after rows returns no partial result; file created 0600 before SQLite opens it and parents 0700; WAL, `synchronous = FULL`, foreign keys, 5 s busy timeout, each read back; `BEGIN IMMEDIATE` transactions with rollback; nested transactions refused; version floor 3.43.0 checked before anything is created; `backup(to:)` never overwrites and leaves nothing on failure.

## SemVer policy

- **Patch:** a fix with no public change (0.2.1 is the model), a doc change, a test change, a dependency-range widening.
- **Minor:** additive public API; a new `Configuration` field with a default; raising `SQLiteVersion.minimumSupported` is **not** minor (see major); a new migration helper; a new `SwiftSQLiteTesting` helper; raising the swift-tools-version only when every host in the portfolio resolves it, announced in the CHANGELOG (decision D4).
- **Major:** removing or renaming a public symbol, changing a signature, **a new `SQLiteError` case** (consumers switch exhaustively; SwiftDiagnosticsHub does today), a new requirement on `SQLiteBindable`, a new case on `SQLiteValue`, a changed default of `Configuration` (journal, synchronous, busy timeout, file and directory modes, foreign keys), raising the default SQLite floor above 3.43.0 or a platform floor in `Package.swift`, changing the typed-throws error type (`SQLiteError`), changing the `isolated SQLiteDatabase` closure shape of `transaction` or `SQLiteMigration`, and any change to the on-disk contract below.
- **Open enums:** the package is source-distributed, so Swift has no way to mark an enum open; adding a case is always source-breaking for a consumer that switches exhaustively. Policy: `SQLiteError` and `SQLiteValue` are closed (a case is a major). `Configuration.Access`, `Journal` and `Synchronous` are input enums that consumers set and do not switch on (no dependent switches on them: UNVERIFIED for repos outside the four), so a new case there is a **minor**, stated in the Stability article. Decision D3.
- **On-disk contract.** SwiftSQLite has no file format of its own: the file is a SQLite 3 database. What 1.0 freezes is how it uses `PRAGMA user_version`: the stamp equals the highest migration version applied (1, 2, 3, no gaps); each migration and its stamp are one transaction; a file whose stamp is higher than the newest migration is refused with `schemaTooNew` and left byte-for-byte unchanged; a file at stamp 0 with existing tables is adopted by an idempotent migration 1; the migration list is validated (no gap, duplicate or version below 1) before anything changes. The package never writes `application_id`. The journal mode (WAL) is persistent in the file; opening with `.delete` converts it. A caller must not set `user_version` itself (SwiftPasskeyServer's tests do so on a throwaway copy, which is fine).
- **Module and system library.** On Apple platforms the code imports the SDK's `SQLite3`; the manifest names no pkg-config or Homebrew provider there (Homebrew's arm64-only copy breaks a universal build). On Linux (and Android in the manifest, never tried) the target `CSwiftSQLite` is a system library using pkg-config `sqlite3` and the apt provider `libsqlite3-dev`; its module map links `sqlite3`, the shim header includes `<sqlite3.h>`, with `/usr/include/sqlite3.h` as the fallback. A Linux host therefore needs `libsqlite3-dev` installed. The target is named `CSwiftSQLite` because `CSQLite` already exists in swift-oauth and clashes in a graph holding both. `CSwiftSQLite` is not a product and its name is not part of the contract. **Platform floors** frozen as in `Package.swift`: macOS 14, iOS 17, watchOS 10, tvOS 17, visionOS 1; raising one is a major. Verified platforms are macOS (arm64, SDK SQLite 3.54.0 on the build machine) and Ubuntu x86_64 (SQLite 3.46.1, Swift 6.4.3, 2026-12-02). iOS, watchOS, tvOS, visionOS, Android, musl and other distros are UNVERIFIED, and the README should say so rather than imply them.

## What is NOT safe to freeze yet, and why

1. **The macOS 14 and iOS 17 system SQLite version.** The 3.43.0 floor was chosen from recollection and recorded as UNVERIFIED in the CHANGELOG. If macOS 14's library is older, every such device refuses to open (it fails closed), so the documented platform floor would be a promise the library cannot keep, and the fix (a lower SQLite floor) would be a default change, hence a major. Needs one run on a macOS 14 machine (owner-only) or a softened README claim.
2. **`ApproachableConcurrency` as an upcoming-feature setting on all three targets.** It bundles `NonisolatedNonsendingByDefault`, which changes where nonisolated `async` functions run; `BusyLock.acquire` and `release` are such functions in a public final class. The effect on callers is UNVERIFIED. Either pin the behaviour with a test (a caller on the main actor) or state it in the Stability article.
3. **The iOS, watchOS, tvOS and visionOS floors.** Declared, never built (UNVERIFIED). Either build for one simulator destination once, or keep the manifest and state "verified: macOS, Linux" only.
4. **`backup(to:)` on filesystems that refuse hard links** (some container volumes, FAT/exFAT): it links the finished copy into place. Behaviour there is UNVERIFIED. The frozen promise is "never overwrites, nothing left on failure", which a failed `link` should satisfy, but no test pins it.
5. **A single connection per actor.** No reader pool. This is a design limit, not an API risk: a pool would be additive (a new type or `Configuration` field), so it is safe to leave out.

## Should any source change happen before 1.0?

- **Breaking, recommended:** the internalizations in the candidates table (at minimum `SQLIdentifier` and `ExecutionResult.init`). No dependent is affected (verified by grep); they all compile unchanged. Do them before the baseline is committed so 1.0 is the first inventory.
- **Non-breaking, recommended:** none are required for the contract. Add the fixture and pin tests below (tests only), and fix the README and master plan. An `@unknown default`-style escape for `SQLiteError` is not possible in source packages; do not add an `.other` case "just in case": it would make every consumer's exhaustive switch weaker for a hypothetical.
- **Not recommended:** raising the SQLite floor, changing any default, adding a reader pool or `RETURNING`/Codable helpers (all additive later, none needed by the four dependents).

## Work in order (about 11 hours, one session, about 1.5 days)

| # | Work | Hours | First failing test or check (red) |
|---|---|---|---|
| 1 | Owner approves this page and the freeze list (G1); decisions D1 to D6; move to `upcoming/` | 0.5 | none |
| 2 | API baseline: `scripts/check-api.sh` and `project/api/SwiftSQLite.api.txt`, `SwiftSQLiteTesting.api.txt`, `breakage-allowlist.txt`, modelled on `SwiftEnrollment/scripts/check-api.sh` (symbol-graph inventory, `diagnose-api-breaking-changes 0.2.1`, no `@_exported`, forbidden-module check adapted: none left, so it checks `SQLite3`/`CSwiftSQLite` do not appear in a public declaration) | 1.5 | the script fails with no inventory file, and with one line removed |
| 3 | Pre-freeze internalizations (per D2), then `check-api.sh --update`. Prove the four dependents still compile: a scratch consumer per dependent against a local checkout, **not committed** | 1.5 | the `--update` diff names exactly the removed symbols; a dependent that used one would fail to compile (none do) |
| 4 | Closed-enum freeze test: exhaustive `switch` with no `default` over `SQLiteError` (20 cases), `SQLiteValue` (5), `Configuration.Access/Journal/Synchronous`; a conformer to `SQLiteBindable` with only the one requirement | 0.75 | delete one case line in the test and it must fail to compile (recorded in the commit) |
| 5 | Manifest-policy test (reads `Package.swift` through `#filePath`): products are exactly `SwiftSQLite` and `SwiftSQLiteTesting`; no `branch:`, `revision:`, `path:`, `exact:`, `unsafeFlags`; tools version 6.2; platforms as frozen; `CSwiftSQLite` linked only on Linux and Android and not a product | 0.75 | a copy of the manifest with `.package(path: ...)` must fail the check |
| 6 | Format pin tests: a committed small database fixture written by 0.2.1 code (two migrations, WAL checkpointed so it is one file) opens, `migrate` applies nothing, rows intact; a fixture stamped `user_version` 99 is refused with `schemaTooNew` and its bytes are unchanged; a defaults pin (journal wal, synchronous 2, foreign keys 1, file 0600, directory 0700, busy 5000 ms) | 1.25 | the fixture is generated by a throwaway script on the 0.2.1 tag, and the test fails if the stamp or table layout is altered |
| 7 | Linux build and test on Starscream (section 19 item 20): rsync a scratch copy (no `.git`, no `.build`), `. ~/starscream-env.sh`, `swift package --disable-dependency-cache resolve`, detached `swift build` and `swift test` with a log (`nohup ... < /dev/null &`). Claim Linux only if the new tests pass there too. Note `libsqlite3-dev` is a prerequisite | 1.5 | `swift test` there with the new fixture tests; a fixture path or byte-order assumption would show |
| 8 | macOS 14 SQLite version: owner runs one check (task for the owner) or the README states "UNVERIFIED on macOS 14" | 0.25 | none |
| 9 | Doc housekeeping per CLAUDE.md: README (status, one Platforms paragraph, adopters, replace the stale "Migration guide" table with current adopters, verified-platform list), `project/master_plan.md` (Key Types table incl. `backup`, Current Status Linux item, Roadmap phase 2 struck through with reasoning, Priorities, Last Updated), CHANGELOG 1.0.0 entry plus **link-reference definitions** for 0.1.0 to 1.0.0, DocC "Stability" article (frozen list, SemVer, closed enums, `user_version` contract, platform and system-library story), session summary | 2.0 | a doc-lint check failing on the "Linux: UNVERIFIED" and "0.1.0 content (unreleased)" lines |
| 10 | `quality-gate --no-cache` to 0 errors and 0 warnings, no suppressions, `swift build` and `swift test` green on the final tree, then tag `1.0.0` (this repo uses no `v`, annotated, as 0.2.1), `git push origin main --follow-tags`, `git ls-remote --tags origin` | 1.0 | gate output |
| 11 | Clean-resolve proof: a scratch package outside every repo that depends on `https://github.com/jpurnell/SwiftSQLite.git` `from: "1.0.0"` resolves (public repo, no key needed) | 0.25 | resolve against the pushed tag |

## Repin list (every manifest that declares SwiftSQLite, origin/main, 2026-12-13)

**Important:** `from: "0.2.1"` means `0.2.1 ..< 1.0.0`. It cannot reach 1.0.0. So **all four** dependents need a manifest edit, not only SwiftDiagnosticsHub.

| Package | Current declaration | Tag today | Edit | Public exposure | Who |
|---|---|---|---|---|---|
| SwiftEnrollment | `from: "0.2.1"` | 1.0.0 (on origin) | `from: "1.0.0"`, release **1.0.1** (manifest-only; no public change, as its Stability article says SwiftSQLite is internal) | none | SwiftEnrollment session |
| SwiftPasskeyServer | `from: "0.2.1"` | 0.21.3 | `from: "1.0.0"`; keep the `configuration:` parameter. It also needs SwiftEnrollment `from: "1.0.1"` | **yes**, `SQLitePasskeyStore.init(path:configuration:)` | SwiftPasskeyServer session |
| SwiftMCPServer | `from: "0.2.1"` | 9.1.1 | `from: "1.0.0"`, release 9.1.2 or 9.2.0 | none (grep of public lines) | SwiftMCPServer session |
| SwiftDiagnosticsHub | `.upToNextMinor(from: "0.2.1")` | 0.14.2 | `from: "1.0.0"` (the upToNextMinor form is the one that most obviously cannot reach 1.0), release 0.14.3 | none (`SQLiteStore` takes a plain `Int32` floor) | SwiftDiagnosticsHub session |

Consequences, in order of how soon they bite:
1. **SwiftEnrollment 1.0.0 declares `from: "0.2.1"`, so a graph with SwiftPasskeyServer 1.0 (SwiftSQLite 1.0) and SwiftEnrollment 1.0.0 does not resolve.** SwiftPasskeyServer 1.0.0 therefore cannot be tagged until SwiftEnrollment 1.0.1 exists on origin. SwiftEnrollment's ten consumers (`from: "1.0.0"`) pick 1.0.1 up without an edit.
2. **VaultMCP** declares SwiftMCPServer (`from: "9.1.1"`), SwiftEnrollment and SwiftPasskeyServer. Once SwiftPasskeyServer needs SwiftSQLite 1.0, VaultMCP resolves only if SwiftMCPServer has released its repin. SwiftMCPServer has eight direct consumers (businessMathMCP, DevGuidelinesMCP, GeoSEOMCP, ijs-mcp-server, panLAN, SearchOperatorMCP, SwiftPushMCP, VaultMCP); only a consumer that also holds a SwiftSQLite 1.0 package is affected.
3. SwiftDiagnosticsHub's consumers: none found under `Tools/` (grep). Its repin is not on the critical path.
4. SwiftSQLite 1.0 itself needs no repin: its only dependency is `swift-docc-plugin`.

## Gates

| Gate | Target |
|---|---|
| G1 scope approved (this page, freeze list, D1 to D6) | 12-14 |
| G2 docs reconciled | 12-15 |
| G3 gate 0/0, tests green on macOS and Linux | 12-15 |
| G4 repins | its own consumers: none. SwiftEnrollment 1.0.1, SwiftPasskeyServer, SwiftMCPServer, SwiftDiagnosticsHub in their own sessions |
| G5 tag and push | 12-15; latest 12-16 |
| G6 wave diamond | scratch package resolving SwiftSQLite 1.0.0 and SwiftEnrollment 1.0.1 together, then adding SwiftPasskeyServer |
| G7 stack-map diff | prepared with the tag; the overlay session applies after approval |

Latest safe date: 12-16 for SwiftSQLite, so SwiftEnrollment 1.0.1 can land 12-17 and SwiftPasskeyServer can still meet its 12-18 date (UNVERIFIED: that date is from the train document).

## Owner-only tasks

- Approve this page and the freeze list; decide D1 to D6.
- Approve `git push origin main --follow-tags` (this session pushes nothing) and the stack-map diff.
- Run `sqlite3 --version` (or open a database with the package) on a macOS 14 machine, or accept the softened claim.
- Confirm that the repository stays public (it holds no secrets, as far as this draft read: the code, tests and docs).
- Approve the manifest edits and releases in the three other repos, and which session owns each.

## Open decisions, each with a recommended default

- **D1. Freeze `SQLiteError` as closed (a case is a major)?** Default: **yes.** SwiftDiagnosticsHub already switches exhaustively. The alternative, a catch-all case, weakens everyone's switch for a hypothetical.
- **D2. Internalize no-user symbols before the baseline?** Default: **`SQLIdentifier` (keep its `invalidIdentifier` case), `ExecutionResult.init`, `SQLiteVersion.check`; keep everything else.**
- **D3. Config enums (`Access`, `Journal`, `Synchronous`) may gain cases in a minor?** Default: **yes**, documented; they are inputs.
- **D4. Raising the tools version is a minor?** Default: **yes if every host resolves it, announced in the CHANGELOG.** The owner may prefer major.
- **D5. Is `SwiftSQLiteTesting` frozen on the same terms?** Default: **yes**, it is small (3 types, 1 extension method) and two dependents use it. Alternative: freeze it as "test support, a break is a minor"; rejected as it would invite churn in the dependents' tests.
- **D6. Claim only macOS and Linux as verified?** Default: **yes**; keep the five Apple platforms in the manifest as floors, say which were run.
- **D7. Tag as `1.0.0` on 0.2.1 plus the above, not cut a `0.3.0` first?** Default: **straight to 1.0.0.** No behaviour changes are planned.

## Risks (honest)

- **Linking.** The system SQLite is whatever the OS ships; the floor check passes on macOS 27's 3.54.0 and Ubuntu's 3.46.1, but behaviour on macOS 14's library is untested (UNVERIFIED). A Linux build needs `libsqlite3-dev`; a missing header gives `#error "SQLite3 header not found"`. Alpine, Android and musl are untried.
- **Threading and Sendable.** One actor per connection plus `FULLMUTEX`; the one `nonisolated(unsafe)` handle is justified in a comment because isolated deinit needs macOS 15.4 and the package floor is macOS 14. Concurrent cross-connection opening had a real bug (0.2.1, about 31% of Linux opens before the fix); the 300-round regression test passes, but the class of bug (lock behaviour inside SQLite) is not closed by a type system. A second process on the same file is supported by WAL but is tested only in the package's own tests, not in the dependents' deployments.
- **Strict concurrency and Swift 6.** Typed throws and an `isolated SQLiteDatabase` closure parameter are public and rely on 6.x inference. They compile today on 6.4.3 only (Starscream verified 6.4.3 on 2026-12-02; the manifest says tools 6.2). A build on a 6.2 or 6.3 compiler is UNVERIFIED, though the train says the oldest host resolves 6.2 manifests.
- **Exhaustive switches in dependents.** SwiftDiagnosticsHub's mapping names all 20 `SQLiteError` cases. A new case later forces a major and a coordinated release. This is the main reason D1 is "closed".
- **Deployed use is thin.** Four dependents, all recent; the "one real consumer on the tagged release from a clean resolve" bar is met only after SwiftEnrollment 1.0.1 (or SwiftDiagnosticsHub) resolves 1.0.0 by URL. Which SwiftSQLite version each deployed build used was not confirmed.
- **Schedule.** The chain is serial: SwiftSQLite 1.0.0, then SwiftEnrollment 1.0.1, then SwiftPasskeyServer. A defect found after 1.0 forces a 1.0.1 and repeats the chain. Shared host and hooks add 30 to 60 minutes per push.
- **Docs drift** already exists in this repo (README, master plan, CHANGELOG links); item 9 is not optional.

## Estimate

- SwiftSQLite 1.0.0: about 11 hours of session work, about 1.5 days, including Linux and the doc pass. Tagged 12-15 if approved 12-14.
- SwiftEnrollment 1.0.1 (floor edit, `swift package update SwiftSQLite`, 142 tests, gate, tag, push, Linux re-run): about 2 hours, 12-16.
- SwiftPasskeyServer repin (its own session): about 1 to 2 hours after 1.0.1 is on origin.
- SwiftMCPServer and SwiftDiagnosticsHub manifest releases: about 1 hour each, off the critical path except for VaultMCP's graph.
- Elapsed from approval to SwiftPasskeyServer able to tag: about 3 days, with about 1 day of slack against 12-18.
