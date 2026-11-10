#ifndef CSWIFTSQLITE_SHIM_H
#define CSWIFTSQLITE_SHIM_H

#if __has_include(<sqlite3.h>)
#include <sqlite3.h>
#elif __has_include("/usr/include/sqlite3.h")
#include "/usr/include/sqlite3.h"
#else
#error "SQLite3 header not found"
#endif

#endif /* CSWIFTSQLITE_SHIM_H */
