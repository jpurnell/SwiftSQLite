# Opening a database safely

What ``SQLiteDatabase`` does when it opens a file, in order, and the failure each step prevents.

## Overview

Opening looks like one call, but the order of its steps is the point. Every step below exists because a hand-written wrapper in
the portfolio once skipped it.

1. **The library version is checked first.** `sqlite3_libversion_number()` is compared with ``SQLiteVersion/minimumSupported``
   (and with ``SQLiteDatabase/Configuration/minimumVersion`` if you raised it). A stale system library throws
   ``SQLiteError/versionTooOld(found:required:)`` before any file exists, so a device with an old SQLite fails closed rather than
   running known-vulnerable code against your data.
2. **Parent directories are created owner-only.** Missing ancestors are created with mode 0700. Directories that already exist
   are never changed, because they belong to the caller.
3. **The file is created with its final mode before SQLite touches it.** SQLite would create it with the process umask,
   typically 0644, and a later `chmod` leaves a window in which the file is world-readable. SwiftSQLite creates it with
   `open(2)` and an exact 0600, then lets SQLite open the existing, empty file (a zero-length file is a valid empty database).
   An existing file is tightened to the configured mode. The `-wal` and `-shm` files SQLite creates take the main file's mode.
   Set `fileMode` to `nil` only if you mean to leave the mode to the umask.
4. **The path is used literally.** It is never interpreted as a URI, so a path containing `?` or `#` is a path.
5. **The connection is opened `FULLMUTEX`,** read-write or read-only. A read-only connection never creates the file.
6. **A busy timeout is set,** five seconds by default. Without one, the first write that overlaps a second process fails at once
   with ``SQLiteError/busy(message:)``.
7. **The journal mode is set and read back.** WAL by default, so a second process (a command-line tool, say) can read while the
   first writes. The read also makes a file that is not a database fail here, as ``SQLiteError/notADatabase(message:)``.
8. **`synchronous = FULL` and `foreign_keys = ON` are set and read back.** A setting that SQLite quietly ignored would otherwise go
   unnoticed.

## Statements

Statement text is ``SQL``, which can only be a string literal. A value spliced into a statement, `"... WHERE id = \(id)"`, does not
compile, so the whole class of injection by interpolation cannot be written. Values are bound: `Int` as a 64-bit integer, never
text; `Date` as whole milliseconds, throwing rather than storing a wrong time.

A statement succeeds only when it runs to completion. If a step fails after some rows were read, ``SQLiteDatabase/query(_:_:)``
throws and returns no rows, instead of returning the part it had as if it were the answer.

## Transactions and schema

``SQLiteDatabase/transaction(_:)`` is `BEGIN IMMEDIATE`, so a conflict with another writer is found at the start, and any error
thrown inside rolls everything back. `migrate` versions the schema on `PRAGMA user_version`.
