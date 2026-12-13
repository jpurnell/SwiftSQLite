# SwiftSQLite Capability Map

**Purpose:** Scannable inventory of what this project can do — feature areas, key types, external interfaces, and application domains.

**Last reviewed:** 2026-12-13 (`SQLIdentifier` is internal since 1.0.0)

> **Format reference:** See `development-guidelines/rules/capability_map.md` for field definitions,
> naming conventions, and maintenance rules.

---

## Safe opening

**Key types:** `SQLiteDatabase`, `SQLiteDatabase.Configuration`, `SQLiteVersion`
**Interfaces:** internal library (Swift package product `SwiftSQLite`)
**Applications:** an owner-only database file created 0600 with 0700 parents, WAL, busy timeout, minimum-version floor, read-only mode, in-memory databases for tests.

## Statements and values

**Key types:** `SQL`, `SQLiteValue`, `SQLiteBindable`, `SQLiteRow`, `SQLiteTimeStorage`
**Interfaces:** internal library
**Applications:** literal-only SQL, bound parameters, typed row reads by storage class, millisecond or REAL-second time storage.

## Transactions and migrations

**Key types:** `SQLiteDatabase`, `SQLiteMigration`
**Interfaces:** internal library
**Applications:** `BEGIN IMMEDIATE` transactions with rollback; versioned schema on `PRAGMA user_version`; adopting an existing unversioned database.

## Errors

**Key types:** `SQLiteError`
**Interfaces:** internal library
**Applications:** one typed error mapped from SQLite result codes, never carrying bound values.

## Test support

**Key types:** `TemporaryDatabase`, `BusyLock`, `CorruptFile`
**Interfaces:** Swift package product `SwiftSQLiteTesting` (test targets only)
**Applications:** throwaway databases, lock-contention fault injection, corrupt-file fixtures.
