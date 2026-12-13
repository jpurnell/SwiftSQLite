# ``SwiftSQLite``

One small, dependency-free wrapper over the system SQLite library.

## Overview

SwiftSQLite owns the parts every store re-implements: opening with safe flags and an owner-only file, a busy timeout,
bound statements, typed rows, transactions, versioned migrations and a typed error. Statement text is ``SQL``, which can only be
a string literal, so a value cannot be spliced into a statement; every value is a bound parameter.

Domain stores (an outbox, a registry, an issue table) keep their own SQL and row mapping. The package defines no store protocol,
no query builder and no observation.

## Topics

### Essentials

- <doc:OpeningADatabaseSafely>
- ``SQLiteDatabase``
- ``SQLiteDatabase/Configuration``

### Statements and values

- ``SQL``
- ``SQLiteValue``
- ``SQLiteBindable``
- ``SQLiteRow``
- ``SQLiteTimeStorage``

### Schema versions

- <doc:AdoptingAnExistingDatabase>
- ``SQLiteMigration``
- ``SQLiteVersion``

### Errors

- ``SQLiteError``

### What 1.0 promises

- <doc:Stability>
