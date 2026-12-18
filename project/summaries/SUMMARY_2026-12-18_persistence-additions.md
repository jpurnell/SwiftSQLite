# Session summary, 2026-12-18: SwiftSQLite 1.2.0

## What was done
Designed, built and released what BusinessMath-Persistence needs to leave GRDB, plus an engine seam so the SQLite library could one day be swapped.

- **G3**, `Configuration.cacheSizeKiB` and `memoryMapSize` (both `nil` by default).
- **Engine seam** (internal): `SQLiteEngine` and `SQLiteConnection`; `SystemSQLiteEngine.swift` is the only file importing `SQLite3` or `CSwiftSQLite`. No public symbol changed because of it. 129 existing tests passed with no assertion edited; 10 seam tests drive the actor through a scripted engine with no SQLite in it. Performance against 1.1.0: +1.4% and +1.1% on 10,000 inserts, inside the 2% bar.
- **G1**, custom aggregates (`SQLiteAggregate`, `SQLiteFunction`, `Configuration.functions`), aggregate form only. 18 tests including Excel's `STDEV(2,4,4,4,5,5,7,9)` = 2.138089935; the suite is clean under the address sanitizer; two leak tests fail when the release is deliberately broken.
- **G4**, `executeBatch(_:_:)`, built only after a prototype benchmark: 16.3 ms vs 25.3 ms for 10,000 inserts. Atomic outside a transaction; names the row on a bind error.
- **G5**, Linux (Starscream, SQLite 3.46.1), the iOS 27.3 simulator and the visionOS 27.3 simulator, all 173 tests; SQLite 3.54.0 on both simulators.

## Decisions and corrections
- The owner chose to build the additions rather than work around them ("why would we rely on workarounds"). The first proposal had recommended building nothing.
- **G2 was never a gap.** `SQL.placeholders(_:)` already existed; I stopped reading the API list before it. Both proposals say so.
- The first drafts called G1, G2 and G3 "required". They were not; the adversarial review found a workaround for each. Recorded in both proposals as a lesson: check a requirement against the whole source before writing it down, and again before arguing it away.
- The seam stays **internal** (owner: "fine to make it internal for now"). A protocol designed from one implementation is usually wrong.
- "Custom functions" needed no C target: SQLite's C API is called from Swift and the callbacks are Swift functions in one internal file.

## Not done
- The Persistence port itself (its proposal needs a note that G1, G3 and G4 now exist).
- The declared floors (iOS 17, visionOS 1, macOS 14), physical devices, watchOS and tvOS.
- Whether Turso's C API can be linked in place of system SQLite.

## Next
1. Update `BusinessMath-Persistence/project/plans/proposals/SwiftSQLiteAdoption.md`, then the port, in layers with the suite green.
2. The Persistence screening SQL-injection fix, which does not depend on SwiftSQLite and is still open.
