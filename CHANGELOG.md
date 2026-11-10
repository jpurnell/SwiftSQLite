# Changelog

All notable changes to SwiftSQLite are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Package skeleton: library products `SwiftSQLite` and `SwiftSQLiteTesting`, a Linux-only system-library target `CSwiftSQLite`.
- `SQL` (literal-only statement text), `SQLIdentifier`, `SQLiteValue`, `SQLiteBindable`, `SQLiteError`.
- Time helpers: integer milliseconds by default, REAL seconds explicitly, throwing on a date that does not fit.
- `SQLiteVersion`: the minimum-version floor (3.43.0) and its check.

[Unreleased]: https://example.invalid/SwiftSQLite/compare/HEAD
