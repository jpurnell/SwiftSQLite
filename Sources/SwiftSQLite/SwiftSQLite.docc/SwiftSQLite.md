# ``SwiftSQLite``

One small, dependency-free wrapper over the system SQLite library.

## Overview

SwiftSQLite owns the parts every store re-implements: opening with safe flags and an owner-only file, a busy timeout,
bound statements, typed rows, transactions, versioned migrations and a typed error.
