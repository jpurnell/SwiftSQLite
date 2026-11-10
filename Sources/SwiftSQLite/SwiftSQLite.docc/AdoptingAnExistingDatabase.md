# Adopting an existing database

Bring a database file that has no version stamp under migrations without touching its data.

## Overview

Most files deployed today have `user_version = 0` and a schema equal to the `CREATE TABLE IF NOT EXISTS` script the store runs at
startup. Migration 1 of such a store is that same idempotent script. On a deployed file it changes nothing and stamps version 1; on
a new file it creates the tables. Later migrations then add columns and tables as numbered, ordered steps.

A migration and the `user_version` stamp that follows it are one transaction, so a failing migration leaves the file at the
previous version. A file whose version is newer than the newest migration in the list is refused with
``SQLiteError/schemaTooNew(stored:supported:)`` and is left unchanged: an older build must not run against a schema it does not
understand.

## Testing a migration

Test against an old file. Build a database at version k with the first k migrations, then run the full list and assert that only
migrations k+1 onward ran and that the data survived. The `SwiftSQLiteTesting` product opens throwaway databases for this.
