//go:build !cgo

package database

import (
	"context"
	"database/sql"
	"fmt"
	"path/filepath"
	"strings"

	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
	moderncsqlite "modernc.org/sqlite"
)

func registerCineInsightSQLiteDriver() {
	registerSQLiteDriver.Do(func() {
		drv := &moderncsqlite.Driver{}
		drv.RegisterConnectionHook(func(conn moderncsqlite.ExecQuerierContext, dsn string) error {
			pragmas := []string{
				fmt.Sprintf("PRAGMA busy_timeout = %d", sqliteBusyTimeoutMS),
				"PRAGMA foreign_keys = ON",
			}
			if !strings.Contains(dsn, ":memory:") && !strings.Contains(dsn, "mode=memory") {
				pragmas = append(pragmas, fmt.Sprintf("PRAGMA journal_mode = %s", sqliteJournalMode))
			}
			pragmas = append(pragmas,
				"PRAGMA synchronous = NORMAL",
				"PRAGMA temp_store = MEMORY",
				"PRAGMA cache_size = -32768",
				"PRAGMA mmap_size = 268435456",
			)
			for _, pragma := range pragmas {
				if _, err := conn.ExecContext(context.Background(), pragma, nil); err != nil {
					return err
				}
			}
			return nil
		})
		sql.Register(sqliteDriverName, drv)
	})
}

func moderncSQLiteDSN(path string) string {
	sep := "?"
	if strings.Contains(path, "?") {
		sep = "&"
	}
	return fmt.Sprintf("%s%s_txlock=%s&_time_format=sqlite", path, sep, sqliteTxLock)
}

// OpenSQLiteDialector returns a GORM dialector for a read-write CineInsight SQLite database
// using pure-Go modernc.org/sqlite with parity PRAGMAs (busy_timeout, foreign_keys, WAL, immediate txlock).
func OpenSQLiteDialector(path string) gorm.Dialector {
	registerCineInsightSQLiteDriver()
	return sqlite.Dialector{DriverName: sqliteDriverName, DSN: moderncSQLiteDSN(path)}
}

// OpenSQLiteReadOnlyDialector returns a GORM dialector for opening a SQLite snapshot read-only
// without applying write-side PRAGMAs.
func OpenSQLiteReadOnlyDialector(path string) gorm.Dialector {
	dsn := fmt.Sprintf("file:%s?mode=ro&_pragma=busy_timeout(%d)", filepath.ToSlash(path), sqliteBusyTimeoutMS)
	return sqlite.Dialector{DriverName: "sqlite", DSN: dsn}
}
