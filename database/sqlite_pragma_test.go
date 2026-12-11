package database

import (
	"context"
	"database/sql"
	"testing"
	"time"
	"video-master/models"
)

func TestSQLitePoolAppliesPragmasToEveryConnection(t *testing.T) {
	t.Setenv("SQLITE_PATH", "")
	db, err := openBackend(BackendSQLite, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	pool, err := db.DB()
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if got := pool.Stats().MaxOpenConnections; got != 8 {
		t.Fatalf("MaxOpenConnections = %d, want 8", got)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	// Keep all eight checked out so the queries cannot reuse the same connection.
	var conns []*sql.Conn
	for range 8 {
		conn, err := pool.Conn(ctx)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = conn.Close() })
		conns = append(conns, conn)
	}
	for i, conn := range conns {
		for pragma, want := range map[string]int{
			"synchronous": 1,
			"temp_store":  2,
			"cache_size":  -32768,
			"mmap_size":   268435456,
		} {
			var got int
			if err := conn.QueryRowContext(ctx, "PRAGMA "+pragma).Scan(&got); err != nil {
				t.Fatalf("connection %d: PRAGMA %s: %v", i, pragma, err)
			}
			if got != want {
				t.Fatalf("connection %d: PRAGMA %s = %d, want %d", i, pragma, got, want)
			}
		}
		if err := conn.Close(); err != nil {
			t.Fatal(err)
		}
	}
	if got := pool.Stats().Idle; got != 8 {
		t.Fatalf("Idle = %d, want 8", got)
	}
}

func TestSQLiteMemoryPoolUsesOneConnection(t *testing.T) {
	t.Setenv("SQLITE_PATH", ":memory:")
	db, err := openBackend(BackendSQLite, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	pool, err := db.DB()
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if stats := pool.Stats(); stats.MaxOpenConnections != 1 || stats.Idle != 1 {
		t.Fatalf("expected one open and one idle slot, got %+v", stats)
	}
}

func TestVideoEditItemsVersionTracksWrites(t *testing.T) {
	t.Setenv("SQLITE_PATH", "")
	db, err := openBackend(BackendSQLite, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	pool, err := db.DB()
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := ApplySchema(db); err != nil {
		t.Fatal(err)
	}
	project := models.VideoEditProject{Kind: models.VideoEditKindCrop}
	if err := db.Create(&project).Error; err != nil {
		t.Fatal(err)
	}
	item := models.VideoEditItem{ProjectID: project.ID, Seq: 1, PlanJSON: "{}"}
	for _, write := range []struct {
		name string
		run  func() error
	}{
		{"create", func() error { return db.Create(&item).Error }},
		{"update", func() error { return db.Model(&item).Update("error_code", "replace_recovery_pending").Error }},
		{"delete", func() error { return db.Delete(&item).Error }},
	} {
		before := VideoEditItemsVersion()
		if err := write.run(); err != nil {
			t.Fatalf("%s: %v", write.name, err)
		}
		if got := VideoEditItemsVersion(); got != before+1 {
			t.Fatalf("%s: version = %d, want %d", write.name, got, before+1)
		}
	}
}
