# backup(to:) red output (2026-12-02)

`Tests/SwiftSQLiteTests/BackupTests.swift` was written first. It failed to compile because the method did not exist:

```
BackupTests.swift:24:35: error: value of type 'SQLiteDatabase' has no member 'backup'
BackupTests.swift:40:35: error: value of type 'SQLiteDatabase' has no member 'backup'
```

First implementation (create the destination 0600 with O_EXCL, then `VACUUM INTO` it) failed 4 of 6 tests with `statement failed (code 1): output file already exists`: SQLite refuses to write into a file that already exists, even an empty one. The implementation was changed to write into a private 0700 directory beside the destination, set the mode, and hard-link into place. 6 of 6 pass; 89 tests in all pass on macOS and, on 2026-12-02, on Ubuntu x86_64 (Swift 6.4.3, SQLite 3.46.1).
