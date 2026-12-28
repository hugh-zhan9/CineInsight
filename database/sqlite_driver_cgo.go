//go:build cgo

package database

import (
	"database/sql"

	"github.com/mattn/go-sqlite3"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

func registerCineInsightSQLiteDriver() {
	registerSQLiteDriver.Do(func() {
		sql.Register(sqliteDriverName, &sqlite3.SQLiteDriver{ConnectHook: func(conn *sqlite3.SQLiteConn) error {
			for _, pragma := range []string{
				"PRAGMA synchronous = NORMAL",
				"PRAGMA temp_store = MEMORY",
				"PRAGMA cache_size = -32768",
				"PRAGMA mmap_size = 268435456",
			} {
				if _, err := conn.Exec(pragma, nil); err != nil {
					return err
				}
			}
			return nil
		}})
	})
}

// OpenSQLiteDialector returns a GORM dialector for a read-write CineInsight SQLite database.
func OpenSQLiteDialector(path string) gorm.Dialector {
	registerCineInsightSQLiteDriver()
	return sqlite.Dialector{DriverName: sqliteDriverName, DSN: SQLiteDSN(path)}
}

// OpenSQLiteReadOnlyDialector returns a GORM dialector for opening a SQLite snapshot read-only.
func OpenSQLiteReadOnlyDialector(path string) gorm.Dialector {
	return sqlite.Open(path + "?mode=ro")
}
