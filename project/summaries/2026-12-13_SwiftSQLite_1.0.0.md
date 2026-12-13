# SwiftSQLite 1.0.0: completion note

**Date:** 2026-12-13. **Tag:** `1.0.0` (annotated, no `v`, as 0.1.0, 0.2.0 and 0.2.1), on the commit that adds this note. **Not pushed.** Plan: `project/plans/upcoming/OneZeroOnePager.md` (approved by the owner 2026-12-13, D2 amended).

## What shipped

- Same code as 0.2.1 except two symbols made `internal` (owner decision D2, amended): `SQLIdentifier` (its `SQLiteError.invalidIdentifier` case stays public) and `SQLiteDatabase.ExecutionResult.init(changes:lastInsertRowID:)`. The whole `SQLiteVersion` API stays public.
- API baseline: `scripts/check-api.sh`, `project/api/SwiftSQLite.api.txt` (134 symbols), `SwiftSQLiteTesting.api.txt` (12), `breakage-allowlist.txt` (2 entries, a comment each). `swift package diagnose-api-breaking-changes 0.2.1` reports exactly the two approved internalizations before the allowlist and nothing after it.
- Tests (all written red first): `PublicContractTests` (7, no `@testable`), `ManifestPolicyTests` (8 cases), `FormatPinTests` (6 cases, two fixtures written by the 0.2.1 tag). 90 tests became 111, on macOS and on Linux.
- Docs: DocC "Stability" article, README, CHANGELOG (1.0.0 entry with migration notes and link references), master plan, capability map reconciled.
- `Package.resolved` is tracked from now on (see decisions).

## Final gate (`quality-gate --no-cache`, log `/private/tmp/claude-501/-Users-jpurnell-Dropbox-Computer-Development-Swift-Tools-SwiftIdentity/fd25682f-1d56-4d64-8c7b-3b2e85998d21/scratchpad/gate-final.log`)

```
✅ Quality Gate: PASSED
   53 of 53 checkers
   Silenced findings: 1 acknowledged (reason validated) · 0 suppressed (not validated)
     acknowledged by form: // Justification: 1
     by checker: concurrency 1 acknowledged
```

Summary count: 0 error(s), 0 warning(s) (`grep -c "warning:"` of the log: 0; every one of the 53 checkers PASSED, none FAILED).

0 errors, 0 warnings, no suppressions or exclusions added (the one existing `// Justification:` on the `nonisolated(unsafe)` handle is unchanged).

## Linux (Starscream, 2026-12-13)

Commit 46b2f93 (all Sources and Tests of 1.0.0; later commits changed documentation only). `git archive` copy in `~/SwiftSQLite-1.0-linuxcheck`, `. ~/starscream-env.sh`, `swift package --disable-dependency-cache resolve` (swift-docc-plugin 1.5.0, symbolkit 1.0.0), `swift build --build-tests`, `swift test`: **111 tests in 15 suites passed**, 0 warnings. Swift 6.4.3, Ubuntu x86_64, `libsqlite3-dev` 3.46.1 already installed (nothing was installed). Scratch directory to remove: `~/SwiftSQLite-1.0-linuxcheck` (holds `run.log` and a `.build`).

## Blocked or not done

- The SQLite version of macOS 14 and iOS 17: unverified; the docs say so and claim nothing.
- iOS, watchOS, tvOS, visionOS: never built; not claimed.
- DocC could not be generated locally (`swift package generate-documentation` fails with "Bad CPU type in executable" for the docc binary), so the symbol links in the Stability article were checked by reading, not by DocC. The gate's doc checkers passed.
- Dependents were checked by read-only `git grep` of each `origin/main`, not by compiling a scratch copy (the plan allowed either).
- Not pushed. G6 (the wave diamond check) and the clean-resolve proof against the pushed tag need the push first.

## Repin list (each manifest read from `origin/main`, 2026-12-13)

| Package | Current declaration | Latest tag | Edit |
|---|---|---|---|
| SwiftEnrollment | `from: "0.2.1"` | 1.0.0 | require 1.0.0 or later, release 1.0.1 (manifest only). SwiftPasskeyServer 1.0.0 cannot resolve with SwiftSQLite 1.0 until it exists |
| SwiftPasskeyServer | `from: "0.2.1"` | 0.21.3 | require 1.0.0 or later; keeps `SQLitePasskeyStore.init(path:configuration:)`; needs SwiftEnrollment 1.0.1 |
| SwiftMCPServer | `from: "0.2.1"` | 9.1.1 | require 1.0.0 or later, release 9.1.2 or 9.2.0 |
| SwiftDiagnosticsHub | `.upToNextMinor(from: "0.2.1")` | 0.14.2 | require 1.0.0 or later, release 0.14.3 |

`git grep` of those four `origin/main` trees (Sources and Tests) finds no use of `SQLIdentifier` and no construction of `ExecutionResult`, so none needs a source edit.

## Stack-map overlay diff (PREPARED, NOT APPLIED; `StackMapKit/overlay/overlay.json`, node `SwiftSQLite`, line 120)

`status` is already `"shipped"`; only `note` changes.

```diff
-      "note": "2026-12-04: 0.2.1 (3 tags, 90 tests); the store under SwiftDiagnosticsHub (deployed), SwiftMCPServer's key store, SwiftPasskeyServer and SwiftEnrollment, all shipped. Raised from maturing on those consumers; pre-1.0. Earlier: 0.1.0 (2026-11-09). Linux written but unverified; the 3.43.0 version floor is a belief about what macOS 14 and iOS 17 ship, also unverified. Used by SwiftDiagnosticsHub; the stores it was written to replace have not migrated. Not marked as providing local-store: it is a driver, not an app-facing offline store."
+      "note": "2026-12-13: 1.0.0 (4 tags, 111 tests; API frozen on purpose: project/api, scripts/check-api.sh, DocC Stability). Verified on macOS and on Ubuntu x86_64 (SQLite 3.46.1). The store under SwiftDiagnosticsHub (deployed), SwiftMCPServer's key store, SwiftPasskeyServer and SwiftEnrollment; each still requires 0.2.1 up to 1.0.0 until its own repin release. Not verified: the SQLite version of macOS 14 and iOS 17 (the 3.43.0 floor fails closed), and iOS, watchOS, tvOS and visionOS builds. The stores it was written to replace have not migrated. Not marked as providing local-store: it is a driver, not an app-facing offline store."
```

## Decisions where a default was used

D1, D3, D4, D5, D6, D7 at their defaults as the owner approved. D2 as amended. Other choices: `Package.resolved` tracked (SwiftEnrollment and SwiftWebAuthn track it; this repo never did and did not ignore it; tests passed against the resolved set, swift-docc-plugin 1.5.0 and symbolkit 1.0.0, which a full `swift package update` left unchanged); `Package.swift` gained `exclude: ["Fixtures"]` on the test target to stop SwiftPM warning about the fixture files (a manifest edit, not a Sources edit); the allowlist keeps `#` comments and `check-api.sh` strips them before the digester sees the file (the digester has no comment syntax); `SQLiteBindable` conformer and `@unknown default` tests live in the existing test target, which also holds `@testable` files, but the new file imports `SwiftSQLite` without `@testable`.

## Unexpected

- The pre-commit hook runs the whole gate on every commit (one early commit failed `test-quality` on a float `==`, fixed by `isEqual(to:)`; one failed on SwiftPM's unhandled-files warning, fixed by the `exclude`).
- `swift-api-digester` allowlists cannot hold comments.
- `SQLiteDatabase.close()` leaves an empty `-wal` and a `-shm` beside a WAL database after the process exits; the fixtures were committed without them (the main file holds all the data, verified by reading it with the raw C API).
