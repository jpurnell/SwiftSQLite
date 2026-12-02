# Concurrent first open: red output (2026-12-02)

Reported by the SwiftMCPServer session: two connections opening and migrating one new database together fail with `busy` despite the busy timeout (Starscream, Ubuntu 26.04.1 x86_64, Swift 6.4.3, SQLite 3.46.1: 125 of 400 opens; macOS arm64: 5 of 400).

`Tests/SwiftSQLiteTests/ConcurrentOpenTests.swift` (300 rounds of two concurrent opens) failed on macOS before any change, in three runs:

```
4 of 600 opens failed; first: round 25: open: database busy: database is locked
6 of 600 opens failed; first: round 121: open: database busy: database is locked
8 of 600 opens failed; first: round 21: open: database busy: database is locked
```

The failing step is the open (the journal-mode setup), not the migration. After the retry: 0 of 600 in three runs on macOS and three on Linux; the full suite passes on both.
