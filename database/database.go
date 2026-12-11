package database

import (
	"database/sql"
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"video-master/internal/appdata"
	"video-master/models"

	"github.com/joho/godotenv"
	"github.com/mattn/go-sqlite3"
	"gorm.io/driver/postgres"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

var DB *gorm.DB

const (
	sqliteDriverName              = "cineinsight_sqlite3"
	videoEditItemsChangedCallback = "cineinsight:video_edit_items_changed"
)

var (
	registerSQLiteDriver  sync.Once
	videoEditItemsVersion atomic.Uint64
)

// VideoEditItemsVersion is the generation used to invalidate replacement candidate caches.
func VideoEditItemsVersion() uint64 {
	return videoEditItemsVersion.Load()
}

// BumpVideoEditItemsVersion advances the replacement candidate cache generation.
func BumpVideoEditItemsVersion() {
	videoEditItemsVersion.Add(1)
}

// TracksVideoEditItemChanges reports whether ApplySchema installed the change callbacks.
func TracksVideoEditItemChanges(db *gorm.DB) bool {
	return db.Callback().Create().Get(videoEditItemsChangedCallback) != nil
}

// DefaultImageExtensions 是新库初始化时写入 Settings.ImageExtensions 的默认图片扩展名清单；
// 老库该字段为零值时由使用方回退到本清单（设计 6.2）。
const DefaultImageExtensions = ".jpg,.jpeg,.png,.gif,.webp,.heic,.heif,.dng,.cr2,.cr3,.nef,.arw,.orf,.raf,.rw2,.jxl"

// DefaultProxyCacheLimitBytes 是播放代理目录的默认体积上限（50 GiB，D-005）。
// 0 表示不限，所以这一列不能带 gorm default 标签，默认值只由新库初始化行与
// migrateProxyCacheLimitSetting 给出。
const DefaultProxyCacheLimitBytes int64 = 50 << 30

// DefaultBrowserDownloadConcurrency 是浏览器插件桥接下载队列的默认并发（D-B04）。
// 与代理上限不同，0 在这里不是有意义的取值而是非法值，所以这一列可以带
// gorm default 标签，读取侧还会再归一化一次。
const DefaultBrowserDownloadConcurrency = 2

// PostgresCLIConfig contains the connection fields needed by PostgreSQL client
// tools. Passwords are intentionally exposed only as environment values so
// callers never need to place credentials in process arguments.
type PostgresCLIConfig struct {
	Host     string
	Port     string
	User     string
	Password string
	Database string
	SSLMode  string
}

func PostgresCLIConfigFromEnv() (PostgresCLIConfig, error) {
	config := PostgresCLIConfig{
		Host:     os.Getenv("PG_HOST"),
		Port:     os.Getenv("PG_PORT"),
		User:     os.Getenv("PG_USER"),
		Password: os.Getenv("PG_PASSWORD"),
		Database: os.Getenv("PG_DB"),
		SSLMode:  os.Getenv("PG_SSLMODE"),
	}
	if config.Host == "" {
		return PostgresCLIConfig{}, fmt.Errorf("PG_HOST 不能为空")
	}
	if config.User == "" {
		return PostgresCLIConfig{}, fmt.Errorf("PG_USER 不能为空")
	}
	if config.Database == "" {
		return PostgresCLIConfig{}, fmt.Errorf("PG_DB 不能为空")
	}
	if config.Port == "" {
		config.Port = "5432"
	}
	if config.SSLMode == "" {
		config.SSLMode = "disable"
	}
	return config, nil
}

func (config PostgresCLIConfig) Environment() []string {
	return []string{
		"PGHOST=" + config.Host,
		"PGPORT=" + config.Port,
		"PGUSER=" + config.User,
		"PGPASSWORD=" + config.Password,
		"PGDATABASE=" + config.Database,
		"PGSSLMODE=" + config.SSLMode,
	}
}

// openBackend 按后端打开连接。后续的 AutoMigrate、索引与默认设置初始化两后端共用，
// 不在这里分叉。
func openBackend(backend Backend, dataDir string) (*gorm.DB, error) {
	switch backend {
	case BackendSQLite:
		path := SQLitePath(dataDir)
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			return nil, fmt.Errorf("创建 SQLite 库目录失败 path=%s: %w", path, err)
		}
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
		db, err := gorm.Open(sqlite.Dialector{DriverName: sqliteDriverName, DSN: SQLiteDSN(path)}, &gorm.Config{})
		if err != nil {
			return nil, fmt.Errorf("打开 SQLite 数据库失败 path=%s: %w", path, err)
		}
		pool, err := db.DB()
		if err != nil {
			return nil, fmt.Errorf("打开 SQLite 数据库失败 path=%s: %w", path, err)
		}
		limit := 8
		if path == ":memory:" || strings.Contains(path, "mode=memory") {
			limit = 1
		}
		pool.SetMaxOpenConns(limit)
		pool.SetMaxIdleConns(limit)
		return db, nil
	case BackendPostgres:
		dsn, err := postgresDSNFromEnv()
		if err != nil {
			return nil, err
		}
		db, err := gorm.Open(postgres.Open(dsn), &gorm.Config{DisableAutomaticPing: true})
		if err != nil {
			return nil, fmt.Errorf("打开数据库失败: %w", err)
		}
		pool, err := db.DB()
		if err != nil {
			return nil, fmt.Errorf("打开数据库失败: %w", err)
		}
		if err := pingPostgresOnOpen(pool.PingContext); err != nil {
			_ = pool.Close()
			return nil, fmt.Errorf("打开数据库失败: %w", err)
		}
		return db, nil
	default:
		return nil, fmt.Errorf("不支持的数据库后端: %s", backend)
	}
}

// BackendConfigFileName 是数据目录下后端配置文件的文件名。应用内切换后端（D-PC55）
// 只写这一份。
const BackendConfigFileName = ".env"

// 后端配置文件里的两个键：DB_BACKEND 是下次启动要用的后端，PREVIOUS_BACKEND 是切换之前的后端。
const (
	BackendConfigKey         = "DB_BACKEND"
	PreviousBackendConfigKey = "PREVIOUS_BACKEND"
)

// BackendConfigAdoptable 报告数据目录下的后端配置是不是本版本写出的格式：只有带 PREVIOUS_BACKEND 的
// 才采用。09-01 以来的旧版本切换后端时也往这份文件里写过 DB_BACKEND，但当时这份文件从未被加载，
// 那次切换从未生效；升级后突然采用它，用户会在什么都没做的情况下被换到另一个库。
func BackendConfigAdoptable(values map[string]string) bool {
	return strings.TrimSpace(values[PreviousBackendConfigKey]) != ""
}

func loadEnvConfig(dataDir string) {
	dataDirConfig := ""
	if dataDir != "" {
		dataDirConfig = filepath.Clean(filepath.Join(dataDir, BackendConfigFileName))
	}
	for _, path := range envConfigPaths(dataDir) {
		if _, err := os.Stat(path); err != nil {
			continue
		}
		if path == dataDirConfig {
			values, err := godotenv.Read(path)
			if err != nil {
				log.Printf("读取数据目录下的后端配置失败，本次不采用 err=%v", err)
				continue
			}
			if !BackendConfigAdoptable(values) {
				log.Printf("数据目录下的后端配置缺少 %s（旧版本写入、从未生效的切换），本次不采用", PreviousBackendConfigKey)
				continue
			}
		}
		_ = godotenv.Load(path)
	}
}

// backendStartup 记下本进程启动时确定的后端，以及 DB_BACKEND 当时是否已由进程环境给出；
// guard 与 dataDir 是启动时回落保护的结果与当时的数据目录（D-DBG-02）。
var backendStartup struct {
	mu             sync.Mutex
	resolved       bool
	backend        Backend
	fromProcessEnv bool
	guard          StartupBackendGuard
	dataDir        string
}

// resolveStartupBackend 返回本进程使用的后端。
//
// 首次调用（启动）先判定 DB_BACKEND 是否来自进程环境——必须在加载任何配置文件之前判定——
// 再加载配置文件并解析。之后的调用（PostgreSQL 恢复备份后的重连）不再读配置文件，沿用启动时
// 的结果：本进程启动之后才写入的数据目录 .env（切换后端、切回之前的后端）只在下次启动生效，
// 重连时读进来会让恢复流程中途改连另一个后端。
//
// 「来自进程环境」按变量是否存在判定，空值也算（m5）：godotenv 同样是「存在即不覆盖」，进程环境里
// 有一个 DB_BACKEND= 空值时，数据目录下的配置同样写不进来，应用内切换同样不会生效。
//
// 回落保护（D-DBG-02）也只在首次调用时判定：上次成功打开的是 PostgreSQL、这次却是走默认得到的 SQLite
// 时返回 backend_fallback_blocked，调用方在打开任何库之前就停下。之后的调用沿用这次的结果，不再
// 判定——恢复备份后的重连不会因为启动之后才写的记录被拦。
func resolveStartupBackend(dataDir string) (Backend, error) {
	backendStartup.mu.Lock()
	defer backendStartup.mu.Unlock()
	if backendStartup.resolved {
		if backendStartup.guard.Blocked {
			return "", backendFallbackBlockedError(backendStartup.guard)
		}
		return backendStartup.backend, nil
	}
	_, fromProcessEnv := os.LookupEnv(BackendConfigKey)
	// 同一时刻（加载任何配置文件之前）看启动环境里的 PG_HOST：存在但为空时，配置文件里的 PG_HOST 都写不进来
	// （godotenv 不覆盖已有变量），出错页要说清是它挡住了配置文件（D-DBG-03）。
	launchPGHost, launchPGHostSet := os.LookupEnv("PG_HOST")
	pgHostEmptyInLaunchEnv := launchPGHostSet && strings.TrimSpace(launchPGHost) == ""
	loadEnvConfig(dataDir)
	backend, err := ResolveBackend(backendEnvFromOS())
	if err != nil {
		return "", err
	}
	backendStartup.resolved = true
	backendStartup.backend = backend
	backendStartup.fromProcessEnv = fromProcessEnv
	backendStartup.dataDir = dataDir

	// 「显式」= 加载完所有配置文件后 DB_BACKEND 非空（进程环境或任一配置文件给出，含应用内切换写下的）。
	input := backendGuardInput{resolved: backend, explicit: strings.TrimSpace(os.Getenv(BackendConfigKey)) != ""}
	previous, readErr := readBackendState(dataDir)
	if readErr != nil {
		log.Printf("读取上次使用的数据库后端失败，按没有记录处理 err=%v", readErr)
	}
	input.previous = previous
	// 首次运行缺口（没有记录）的两项只在可能用得上时才去看文件系统。
	if previous == nil && backend == BackendSQLite && !input.explicit {
		_, statErr := os.Stat(SQLitePath(dataDir))
		input.sqliteExists = statErr == nil
		input.postDatabaseArtifacts = !input.sqliteExists && hasPostDatabaseArtifacts(dataDir)
	}
	if reason := backendFallbackBlockReason(input); reason != "" {
		guard := StartupBackendGuard{
			Blocked:                true,
			Reason:                 reason,
			ConfigFiles:            startupConfigFiles(dataDir),
			DataDirConfig:          filepath.Join(dataDir, BackendConfigFileName),
			DataDirConfigStatus:    dataDirConfigStatus(dataDir),
			PGHostEmptyInLaunchEnv: pgHostEmptyInLaunchEnv,
		}
		var previousPostgres *BackendStatePostgres
		if previous != nil {
			guard.PreviousLocation = previous.Location
			previousPostgres = previous.Postgres
		}
		guard.ConfigSnippet = BackendConfigSnippet(previousPostgres)
		backendStartup.guard = guard
		return "", backendFallbackBlockedError(guard)
	}
	return backend, nil
}

// BackendFromProcessEnv 报告启动时 DB_BACKEND 是否已由进程环境给出。为真时数据目录下的后端配置
// 无法生效（godotenv 不覆盖已存在的变量），「需要重启」不能按那份文件判定。
func BackendFromProcessEnv() bool {
	backendStartup.mu.Lock()
	defer backendStartup.mu.Unlock()
	return backendStartup.resolved && backendStartup.fromProcessEnv
}

// envConfigPaths 按优先级从高到低列出要加载的配置文件。godotenv 不覆盖已存在的变量，
// 所以先加载的优先；进程环境变量始终最优先。
//
// 数据目录下的 .env 排第一：应用内切换后端只写这一份，它必须压过随应用分发的
// .env，否则重启后仍连回原来的库（APP-02）。
func envConfigPaths(dataDir string) []string {
	paths := []string{}
	if dataDir != "" {
		paths = append(paths, filepath.Join(dataDir, BackendConfigFileName))
	}
	paths = append(paths, ".env")

	if exePath, err := os.Executable(); err == nil {
		exeDir := filepath.Dir(exePath)
		paths = append(paths,
			filepath.Join(exeDir, ".env"),
			filepath.Join(exeDir, "..", "Resources", ".env"),
		)
	}

	seen := make(map[string]struct{}, len(paths))
	uniquePaths := make([]string, 0, len(paths))
	for _, path := range paths {
		clean := filepath.Clean(path)
		if _, ok := seen[clean]; ok {
			continue
		}
		seen[clean] = struct{}{}
		uniquePaths = append(uniquePaths, clean)
	}
	return uniquePaths
}

// PostgresDSNFromEnv 供切换流程在不改动当前连接的前提下打开目标库。
func PostgresDSNFromEnv() (string, error) { return postgresDSNFromEnv() }

func postgresDSNFromEnv() (string, error) {
	config, err := PostgresCLIConfigFromEnv()
	if err != nil {
		return "", err
	}
	timezone := os.Getenv("PG_TIMEZONE")

	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=%s",
		config.Host, config.Port, config.User, config.Password, config.Database, config.SSLMode,
	)
	if timezone != "" {
		dsn = fmt.Sprintf("%s TimeZone=%s", dsn, timezone)
	}
	return dsn, nil
}

// Backend 是应用可用的数据库后端。
type Backend string

const (
	BackendSQLite   Backend = "sqlite"
	BackendPostgres Backend = "postgres"
)

// LegacySQLiteFileName 是 Postgres 之前那一代使用的库文件名。这里只用于说明
// "刻意不采纳"：机器上若残留这份很久以前的库，自动读它会让用户看到一份陈旧片库
// 且看不出发生了什么。新后端一律用 DefaultSQLiteFileName，旧文件不读、不删。
const LegacySQLiteFileName = "video-master.db"

// DefaultSQLiteFileName 是 SQLite 后端的默认库文件名。
const DefaultSQLiteFileName = "library.db"

// BackendEnv 描述后端判定需要的环境输入。抽成结构体是为了让判定成为纯函数，
// 四种配置组合可以直接断言，不必依赖真实连接。
type BackendEnv struct {
	Backend string // DB_BACKEND
	PGHost  string // PG_HOST
}

// ResolveBackend 决定使用哪个后端。
//
// 规则（设计 D-001）：显式配置优先；未配置时，PG_HOST 存在就沿用 Postgres，
// 否则用 SQLite。第二条是本次改动最硬的兼容性约束——现有安装的 .env 里有
// PG_HOST 而没有 DB_BACKEND，升级后必须仍然连到原来那个库，否则用户会看到
// 一个空片库并以为数据没了。
//
// 非法取值直接报错而不是回退到某个默认值：静默回退会让用户以为连上了 A，
// 实际连的是 B。
func ResolveBackend(env BackendEnv) (Backend, error) {
	switch strings.ToLower(strings.TrimSpace(env.Backend)) {
	case string(BackendSQLite):
		return BackendSQLite, nil
	case string(BackendPostgres):
		return BackendPostgres, nil
	case "":
		if strings.TrimSpace(env.PGHost) != "" {
			return BackendPostgres, nil
		}
		return BackendSQLite, nil
	default:
		return "", fmt.Errorf("不支持的 DB_BACKEND 取值: %s（可选 sqlite / postgres）", env.Backend)
	}
}

// ActiveBackend 返回当前配置的后端。刻意从配置读而不是从 DB.Dialector 取——
// 数据库恢复流程会先关掉句柄再替换文件，那之后仍然需要知道自己在哪个后端上。
func ActiveBackend() Backend {
	backend, err := ResolveBackend(backendEnvFromOS())
	if err != nil {
		// 启动期已经校验过取值；走到这里只可能是环境被中途改坏，
		// 退回 Postgres 与既有行为一致。
		return BackendPostgres
	}
	return backend
}

func backendEnvFromOS() BackendEnv {
	return BackendEnv{Backend: os.Getenv(BackendConfigKey), PGHost: os.Getenv("PG_HOST")}
}

// SQLiteDSN 在库文件路径上附加必须的连接参数。三个参数都不是可选项。
//
// _foreign_keys=1（设计 D-009）：SQLite 默认关闭外键约束，而 Postgres 强制执行。
// 两边不一致会带来一个具体后果——用户在 SQLite 下可能积累孤儿行，随后迁移到
// Postgres 时在中途因外键冲突失败，正好打断"带数据切换"这个功能本身。
//
// _busy_timeout 与 _journal_mode（设计 D-010）：SQLite 是单写者，这保证了不会丢
// 更新，但默认情况下第二个写事务不等锁、直接返回 "database is locked"。本应用有
// AI 打标、各类补全、库监听、字幕队列等后台写入，会持续与用户操作并发，不配等待
// 就会随机报错。WAL 让读不被写阻塞；busy_timeout 让写者排队而不是失败。
// _txlock=immediate（同属 D-010）：GORM 用 DEFERRED 开事务，先读后写。两个事务
// 都先拿了读锁、再同时想升级成写锁时会互相卡死，这种死锁 busy_timeout 解不了——
// 它只对"锁被占用、等一等就好"有效。BEGIN IMMEDIATE 让写事务一开始就取写锁，
// 升级这一步不存在，后来者退化成排队等待。
const (
	sqliteBusyTimeoutMS = 5000
	sqliteJournalMode   = "WAL"
	sqliteTxLock        = "immediate"
)

func SQLiteDSN(path string) string {
	return fmt.Sprintf("%s?_foreign_keys=1&_busy_timeout=%d&_journal_mode=%s&_txlock=%s",
		path, sqliteBusyTimeoutMS, sqliteJournalMode, sqliteTxLock)
}

// SQLitePath 返回 SQLite 库文件路径；SQLITE_PATH 可覆盖默认值。
func SQLitePath(dataDir string) string {
	if custom := strings.TrimSpace(os.Getenv("SQLITE_PATH")); custom != "" {
		return custom
	}
	return filepath.Join(dataDir, DefaultSQLiteFileName)
}

// SQLite 恢复备份时，快照先复制成库文件同目录的隐藏临时文件 `.<库文件名>.cineinsight-restore-<随机>.tmp`，
// 再 rename 覆盖正式库文件（services.BackupService）。命名只在这里定义一次，清扫与创建共用。
const (
	sqliteRestoreTempInfix  = ".cineinsight-restore-"
	sqliteRestoreTempSuffix = ".tmp"
)

// SQLiteRestoreTempPattern 是给 os.CreateTemp 用的临时库文件名模式（`*` 由随机串替换）。
func SQLiteRestoreTempPattern(livePath string) string {
	return "." + filepath.Base(livePath) + sqliteRestoreTempInfix + "*" + sqliteRestoreTempSuffix
}

// isSQLiteRestoreTempName 判断 name 是否是 livePath 的恢复临时库文件名。按前后缀比较而不用 glob：
// 自定义的库文件名里可能有 [ 之类的通配符字符。
func isSQLiteRestoreTempName(livePath, name string) bool {
	prefix := "." + filepath.Base(livePath) + sqliteRestoreTempInfix
	return len(name) > len(prefix)+len(sqliteRestoreTempSuffix) &&
		strings.HasPrefix(name, prefix) && strings.HasSuffix(name, sqliteRestoreTempSuffix)
}

// SweepSQLiteRestoreTemps 删掉库文件目录下崩溃遗留的恢复临时库文件（m4），返回删掉的个数。
// 只删名字符合 SQLiteRestoreTempPattern、且本身是普通文件（不跟随符号链接）的目录项，其他一概不碰；
// 启动时（打开库之前）与每次恢复开始时调用，那时没有恢复在写临时文件。读目录或删除失败只记日志：
// 清扫是回收空间，不应挡住启动或恢复。
func SweepSQLiteRestoreTemps(livePath string) int {
	directory := filepath.Dir(livePath)
	entries, err := os.ReadDir(directory)
	if err != nil {
		if !os.IsNotExist(err) {
			log.Printf("清扫 SQLite 恢复临时文件时读取库目录失败 err=%v", err)
		}
		return 0
	}
	removed := 0
	for _, entry := range entries {
		if !entry.Type().IsRegular() || !isSQLiteRestoreTempName(livePath, entry.Name()) {
			continue
		}
		if err := os.Remove(filepath.Join(directory, entry.Name())); err != nil && !os.IsNotExist(err) {
			log.Printf("清扫 SQLite 恢复临时文件失败 name=%s err=%v", entry.Name(), err)
			continue
		}
		removed++
	}
	return removed
}

// Init 初始化数据库。启动时调用一次；PostgreSQL 恢复备份后的重连也走这里，那时沿用启动时
// 解析出的后端，不再加载配置文件（见 resolveStartupBackend）。
func Init() error {
	// 数据目录由 appdata 统一解析（含旧目录一次性改名），两处必须口径一致。
	// 先解析目录再加载配置：数据目录下的 .env 是配置来源之一。
	dataDir, err := appdata.Resolve()
	if err != nil {
		return err
	}
	// 拦下隐式回落（backend_fallback_blocked）时在这里就返回：建目录、清扫与 openBackend 都还没做，
	// 数据目录里不会出现新的 SQLite 库文件（D-DBG-02）。
	backend, err := resolveStartupBackend(dataDir)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dataDir, 0755); err != nil {
		return fmt.Errorf("创建数据目录失败: %w", err)
	}
	if backend == BackendSQLite {
		// 上次恢复备份中途崩溃会在库目录留下一份库文件大小的隐藏临时文件（m4）。
		if removed := SweepSQLiteRestoreTemps(SQLitePath(dataDir)); removed > 0 {
			log.Printf("启动时清掉 %d 个 SQLite 恢复遗留的临时库文件", removed)
		}
	}

	db, err := openBackend(backend, dataDir)
	if err != nil {
		return err
	}
	published := false
	defer func() {
		if published {
			return
		}
		if sqlDB, closeErr := db.DB(); closeErr == nil {
			_ = sqlDB.Close()
		}
	}()

	if err := ApplySchema(db); err != nil {
		return err
	}
	// 库打开、表建好之后才记下这次的后端（D-DBG-01）；写失败只记日志。
	recordOpenedBackend(dataDir, backend)
	DB = db
	published = true
	return nil
}

// ApplySchema 建表、建索引、补约束并初始化默认设置。
//
// 从 Init 里抽出来是为了能被测试直接调用：这一整串 ensure* 之前没有任何测试覆盖，
// 因为测试建库只走 AutoMigrate，绕开了它们。SQLite 后端上线时正是在这里炸的
// （ensureMediaDetailConstraints 里的 Postgres DO 块），而两个后端的全套测试都没
// 拦住——测试根本没跑到这条路径上。
func ApplySchema(db *gorm.DB) error {
	if err := validateRecommendationIdentity(db); err != nil {
		return err
	}
	// 想看片单的唯一键是 (title, kind)，索引由 AutoMigrate 建。这里只负责在建索引
	// 之前把老库里重复的片名合并掉；补齐 kind 与删掉旧的单列索引在 AutoMigrate
	// 之后由 migrateWatchlistKind 收尾。
	if err := dedupeWatchlistTitlesBeforeSchema(db); err != nil {
		return fmt.Errorf("合并重复想看片名失败: %w", err)
	}
	// 如果表存在，先清理重复数据，避免 AutoMigrate 创建唯一索引失败
	if db.Migrator().HasTable(&models.Video{}) {
		// cleanupReimportedSoftDeletedVideos 已退役（LIB-04，D-PC03）：它把与软删行同路径的
		// 活跃视频在每次启动时直接软删，与「身份不同则新建记录」正面冲突。
		if err := cleanupDuplicateVideos(db); err != nil {
			return fmt.Errorf("清理重复视频失败: %w", err)
		}
	}

	settingsTableExisted := db.Migrator().HasTable(&models.Settings{})
	libraryWatchColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "library_watch_enabled")
	localMetadataColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "local_metadata_enabled")
	aiQualityColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "ai_quality_enabled")
	idleSchedulingColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "idle_scheduling_enabled")
	desktopNotificationsColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "desktop_notifications_enabled")
	proxyCacheLimitColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "proxy_cache_limit_bytes")
	shortFeedEnabledColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "short_feed_enabled")
	// 这一列是"图片 dHash 换算法"那一版才加的，因此"它在 AutoMigrate 之前还不存在"
	// 正好等价于"这个库第一次跑到新版本"，可以拿来当清空旧指纹的一次性判据。
	imagePerceptualHashColumnExisted := settingsTableExisted && db.Migrator().HasColumn(&models.Settings{}, "auto_image_perceptual_hash")
	// enrichment_status 是 NOT NULL DEFAULT 'pending'，AutoMigrate 加列时会把存量行
	// 一并刷成 'pending'，加完就分不出谁是升级前的老条目了。这里先记下来。
	watchlistEnrichmentColumnExisted := db.Migrator().HasTable(&models.WatchlistEntry{}) &&
		db.Migrator().HasColumn(&models.WatchlistEntry{}, "enrichment_status")

	// 自动迁移数据表
	if err := db.AutoMigrate(models.AllModels()...); err != nil {
		return fmt.Errorf("数据库迁移失败: %w", err)
	}
	// 紧贴 AutoMigrate，排在其余迁移之前：判据"列刚建出来"在 AutoMigrate 提交那一刻
	// 就被消费掉了，中间每多一个可失败的步骤，就多一次"列已建好但指纹没清、启动失败、
	// 重启后判据恒为假"的机会。别的迁移漏一次只是某个开关取错默认值，这一条漏一次是
	// 新旧两代哈希混在一起比汉明距离——图片侧没有版本列，这状态不报错也看不出来。
	if err := resetImagePerceptualHashesForAlgorithmChange(db, settingsTableExisted, imagePerceptualHashColumnExisted); err != nil {
		return fmt.Errorf("清空旧版图片指纹失败: %w", err)
	}
	// 同一套「列刚建出来」判据（D-PC45），同样紧贴 AutoMigrate：老库升级后手机端保持开启，
	// 判据一旦被消费掉就再也补不回来。它自带 NULL 自愈，所以排在图片指纹重置之后也不会丢。
	if err := migrateShortFeedEnabledSetting(db, settingsTableExisted, shortFeedEnabledColumnExisted); err != nil {
		return fmt.Errorf("迁移手机端开关失败: %w", err)
	}
	// 紧跟 AutoMigrate：它依赖刚建出的 kind 列与 idx_watchlist_title_kind_source。
	if err := migrateWatchlistKind(db, !watchlistEnrichmentColumnExisted); err != nil {
		return fmt.Errorf("迁移想看片单类型失败: %w", err)
	}
	if err := migrateLibraryWatchSetting(db, settingsTableExisted, libraryWatchColumnExisted); err != nil {
		return fmt.Errorf("迁移实时同步设置失败: %w", err)
	}
	if err := migrateWorkflowFeatureSettings(db, settingsTableExisted, localMetadataColumnExisted, aiQualityColumnExisted); err != nil {
		return fmt.Errorf("迁移本地工作流设置失败: %w", err)
	}
	if err := migrateIdleSchedulingSetting(db, settingsTableExisted, idleSchedulingColumnExisted); err != nil {
		return fmt.Errorf("迁移空闲调度设置失败: %w", err)
	}
	if err := migrateDesktopNotificationsSetting(db, settingsTableExisted, desktopNotificationsColumnExisted); err != nil {
		return fmt.Errorf("迁移桌面通知设置失败: %w", err)
	}
	if err := migrateProxyCacheLimitSetting(db, settingsTableExisted, proxyCacheLimitColumnExisted); err != nil {
		return fmt.Errorf("迁移播放代理上限设置失败: %w", err)
	}
	if err := migrateJXLImageExtension(db); err != nil {
		return fmt.Errorf("迁移默认图片扩展名失败: %w", err)
	}
	// 以下三个迁移排在全部「列刚建出来」迁移之后（P-001 评审 Minor 1）：它们的判据都看数据本身（mode = ''、值 <= 0 / NULL、唯一索引是否在位），
	// 不依赖 AutoMigrate 之前的观测，可以重复执行。
	if err := migrateStructureSettings(db); err != nil {
		return err
	}
	if err := migrateViewingDiary(db); err != nil {
		return fmt.Errorf("迁移观看日记失败: %w", err)
	}
	if err := migrateTrashEntryMode(db); err != nil {
		return fmt.Errorf("回填回收站模式失败: %w", err)
	}
	if err := migrateCleanupThresholdSettings(db); err != nil {
		return fmt.Errorf("迁移清理阈值失败: %w", err)
	}
	if err := migrateSceneSettings(db); err != nil {
		return fmt.Errorf("迁移场景检索设置失败: %w", err)
	}
	if err := migrateGlossaryUniqueKey(db); err != nil {
		return fmt.Errorf("迁移术语表唯一键失败: %w", err)
	}
	if err := migrateMovieChartMarkEntryOrigin(db); err != nil {
		return fmt.Errorf("回填榜单标记片单来源失败: %w", err)
	}
	if err := ensureVideoPathUniqueIndex(db); err != nil {
		return fmt.Errorf("创建视频路径唯一索引失败: %w", err)
	}
	if err := ensureImagePathUniqueIndex(db); err != nil {
		return fmt.Errorf("创建图片路径唯一索引失败: %w", err)
	}
	if err := ensureMediaDetailConstraints(db); err != nil {
		return fmt.Errorf("创建媒体详情约束失败: %w", err)
	}
	ensureCoreQueryIndexes(db)
	ensureImageQueryIndexes(db)
	ensureAITaggingIndexes(db)
	if err := EnsureImageAITaggingIndexes(db); err != nil {
		return fmt.Errorf("迁移图片标签候选索引: %w", err)
	}
	ensureShortFeedIndexes(db)
	ensureSubtitleSearchIndexes(db)
	// 2026-09-01 裁决：手机端点赞由自动标签改为 videos/images.is_liked 列。
	// 一次性把已有的标签关联转成列值，然后删掉那个自动标签。幂等，标签不存在则空转。
	if err := migrateShortFeedLikedTagToColumn(db); err != nil {
		return fmt.Errorf("迁移短视频点赞标签失败: %w", err)
	}
	// 2026-08-18 裁决：图片 AI 产出由描述改为标签，遗留的描述与其语义向量一次性删除。
	// 幂等，表已删则空转。放在迁移与索引之后，确保它面对的是已经就位的表结构。
	CleanupLegacyImageDescriptions(db)
	// 播放事件账本（D-011）：老库里只有 videos.last_played_at 这一个时间点，
	// 一次性把它回填成一条 legacy 事件，让热力图升级后不至于空一年。幂等。
	if err := backfillLegacyPlayEvents(db); err != nil {
		return fmt.Errorf("回填历史播放事件失败: %w", err)
	}
	// 初始化默认设置
	var settings models.Settings
	if err := db.First(&settings).Error; err == gorm.ErrRecordNotFound {
		// 默认支持的视频格式
		favoritesUnifiedAt := time.Now()
		defaultExts := ".mp4,.avi,.mkv,.mov,.wmv,.flv,.webm,.m4v,.ts,.3gp,.mpg,.mpeg,.rm,.rmvb,.vob,.divx,.f4v,.asf,.qt"
		settings = models.Settings{
			ConfirmBeforeDelete:          true,
			AutoStructureEnabled:         true,
			DeleteOriginalFile:           false,
			VideoExtensions:              defaultExts,
			ImageExtensions:              DefaultImageExtensions,
			PlayWeight:                   2.0, // 默认 1次播放 = 2次随机播放
			RandomHalfLifeDays:           90,
			AutoScanOnStartup:            true,
			LibraryWatchEnabled:          true,
			LocalMetadataEnabled:         true,
			AIQualityEnabled:             true,
			ShortFeedMaxDurationMinutes:  5,
			ShortFeedFeedbackSyncEnabled: true,
			LogEnabled:                   true,
			SubtitleTranslationProvider:  "deepl",
			SubtitleWhisperXModel:        "medium",
			SubtitleWhisperXBatchSize:    8,
			AITaggingFrameCount:          0,
			AITaggingImagesPerRequest:    10,
			AITaggingSubtitleCharLimit:   4000,
			AITaggingStartupBatchSize:    10,
			AITaggingMaxExtraFrames:      20,
			BackupRetentionCount:         7,
			BackupIntervalHours:          24,
			IdleSchedulingEnabled:        true,
			IdleThresholdMinutes:         5,
			DesktopNotificationsEnabled:  true,
			ProxyCacheLimitBytes:         DefaultProxyCacheLimitBytes,
			BrowserDownloadConcurrency:   DefaultBrowserDownloadConcurrency,
			// 默认非零 / 默认随新旧库而异的列不带 gorm default，新库在这里显式写值。
			ShortFeedEnabled:    false,
			CleanupShortSeconds: DefaultCleanupShortSeconds,
			CleanupLowWidth:     DefaultCleanupLowWidth,
			CleanupLowHeight:    DefaultCleanupLowHeight,
			// 场景检索采样间隔（D-MW-SCENES）：默认非零，同上显式写值；提供方显式写 local。
			SceneVisualProvider:        "local",
			SceneVisualIntervalSeconds: DefaultSceneVisualIntervalSeconds,
			// 新库没有需要合并的旧互动数据，直接盖章，免得之后误跑一次合并。
			FavoritesUnifiedAt: &favoritesUnifiedAt,
		}
		if err := db.Create(&settings).Error; err != nil {
			return fmt.Errorf("初始化默认设置失败: %w", err)
		}
	} else if err != nil {
		return fmt.Errorf("读取默认设置失败: %w", err)
	}
	// 收藏与点赞并集迁移（D-PC40）：靠 favorites_unified_at 只执行一次，放在默认设置行
	// 就位之后，这样 settings 为空表的新库也是「已盖章」。
	if err := migrateUnifyFavorites(db); err != nil {
		return fmt.Errorf("合并收藏与点赞失败: %w", err)
	}
	if err := ensureCollectionEpisodeRoots(db); err != nil {
		return fmt.Errorf("初始化作品集版本失败: %w", err)
	}
	if err := registerMaintenanceCallbacks(db); err != nil {
		return fmt.Errorf("注册数据库维护屏障失败: %w", err)
	}
	bumpVideoEditItemsVersion := func(tx *gorm.DB) {
		if tx.Statement.Table == "video_edit_items" && tx.Error == nil && tx.RowsAffected > 0 {
			videoEditItemsVersion.Add(1)
		}
	}
	callbacks := db.Callback()
	if !TracksVideoEditItemChanges(db) {
		if err := errors.Join(
			callbacks.Create().After("gorm:commit_or_rollback_transaction").Register(videoEditItemsChangedCallback, bumpVideoEditItemsVersion),
			callbacks.Update().After("gorm:commit_or_rollback_transaction").Register(videoEditItemsChangedCallback, bumpVideoEditItemsVersion),
			callbacks.Delete().After("gorm:commit_or_rollback_transaction").Register(videoEditItemsChangedCallback, bumpVideoEditItemsVersion),
		); err != nil {
			return fmt.Errorf("注册视频编辑项变更回调失败: %w", err)
		}
	}
	if err := initializeStructureCutoff(db); err != nil {
		return err
	}
	return finishRecommendationIdentity(db)
}

func migrateLibraryWatchSetting(db *gorm.DB, settingsTableExisted, libraryWatchColumnExisted bool) error {
	if !settingsTableExisted || libraryWatchColumnExisted {
		return nil
	}
	return db.Model(&models.Settings{}).Where("1 = 1").Update("library_watch_enabled", false).Error
}

func migrateWorkflowFeatureSettings(db *gorm.DB, settingsTableExisted, localMetadataColumnExisted, aiQualityColumnExisted bool) error {
	if !settingsTableExisted {
		return nil
	}
	if !localMetadataColumnExisted {
		if err := db.Model(&models.Settings{}).Where("1 = 1").Update("local_metadata_enabled", false).Error; err != nil {
			return err
		}
	}
	if !aiQualityColumnExisted {
		return db.Model(&models.Settings{}).Where("1 = 1").Update("ai_quality_enabled", true).Error
	}
	return nil
}

// migrateIdleSchedulingSetting 把老库的空闲调度开关刷成开（D-032）。
//
// 与 migrateLibraryWatchSetting 同一套路：AutoMigrate 只保证新列存在，
// 列的默认值在不同后端上未必会回填到已有行；默认开的开关一旦漏掉这一步，
// 老用户升级后就在毫不知情的情况下失去了这个功能。
func migrateIdleSchedulingSetting(db *gorm.DB, settingsTableExisted, idleSchedulingColumnExisted bool) error {
	if !settingsTableExisted || idleSchedulingColumnExisted {
		return nil
	}
	return db.Model(&models.Settings{}).Where("1 = 1").Update("idle_scheduling_enabled", true).Error
}

// migrateDesktopNotificationsSetting 把老库的桌面通知开关刷成开（D-013）。
//
// 与 migrateIdleSchedulingSetting 同一套路，理由也一样：这一列不带 gorm default
// 标签（否则双向迁移器会把用户关掉的开关翻回 true），默认开就只能靠这里显式刷。
// 只在"表已存在、列是这一轮才建出来"时执行，用户自己关掉之后重启不受影响。
func migrateDesktopNotificationsSetting(db *gorm.DB, settingsTableExisted, desktopNotificationsColumnExisted bool) error {
	if !settingsTableExisted || desktopNotificationsColumnExisted {
		return nil
	}
	return db.Model(&models.Settings{}).Where("1 = 1").Update("desktop_notifications_enabled", true).Error
}

// resetImagePerceptualHashesForAlgorithmChange 把老库里按旧算法算出的图片 dHash
// 一次性清空，交给图片指纹补全任务重算（D-CD02）。
//
// 旧实现每个格子只采一个像素，新实现取格子均值，两代哈希的数值不可比：混在一起比
// 汉明距离只会得出一堆无意义的结论。图片侧没有算法版本列（视频同源侧有，靠
// sameSourceFingerprintVersion 自然失效），所以只能显式清。代价可接受——缩略图都在
// 本地缓存里，重算不碰原文件、也不需要外置盘在线。
//
// 触发判据与上面几个设置迁移同一套路：只在"settings 表已存在、而
// auto_image_perceptual_hash 是这一轮才建出来的"时执行一次。全新库没有存量指纹，空转。
//
// 刻意用 Unscoped 且不按 is_stale 过滤：软删或失效的图片将来可能恢复，给它们留着
// 一份旧算法的指纹比清掉更糟——恢复之后它永远和新指纹比不上，还不报任何异常。
func resetImagePerceptualHashesForAlgorithmChange(db *gorm.DB, settingsTableExisted, imagePerceptualHashColumnExisted bool) error {
	if !settingsTableExisted || imagePerceptualHashColumnExisted {
		return nil
	}
	if !db.Migrator().HasTable(&models.Image{}) {
		return nil
	}
	// UpdateColumns 而不是 Updates：后者会顺手刷 images.updated_at，而 D-CD02 授权
	// 清空的只有这三列。破坏性迁移多写一列是多一份将来没人说得清的改动。
	result := db.Unscoped().Model(&models.Image{}).
		Where("perceptual_hash <> ? OR hash_source_size <> ? OR hash_source_mod_time_ns <> ?", "", 0, 0).
		UpdateColumns(map[string]interface{}{
			"perceptual_hash":         "",
			"hash_source_size":        0,
			"hash_source_mod_time_ns": 0,
		})
	if result.Error != nil {
		return result.Error
	}
	if result.RowsAffected > 0 {
		log.Printf("[Migration] 图片 dHash 换算法：已清空 %d 行旧指纹，等待补全任务重算", result.RowsAffected)
	}
	return nil
}

// migrateProxyCacheLimitSetting 把老库的播放代理上限刷成 50 GiB（D-005）。
//
// 与上面两个开关同一套路，理由更硬一层：0 在这一列上是"不限"这个真实取值，
// 带 gorm default 标签会让双向迁移器把用户设的"不限"翻回 50 GiB。
// 只在"表已存在、列是这一轮才建出来"时执行，用户自己改过之后重启不受影响。
func migrateProxyCacheLimitSetting(db *gorm.DB, settingsTableExisted, proxyCacheLimitColumnExisted bool) error {
	if !settingsTableExisted || proxyCacheLimitColumnExisted {
		return nil
	}
	return db.Model(&models.Settings{}).Where("1 = 1").Update("proxy_cache_limit_bytes", DefaultProxyCacheLimitBytes).Error
}

func migrateJXLImageExtension(db *gorm.DB) error {
	const legacyDefault = ".jpg,.jpeg,.png,.gif,.webp,.heic,.heif,.dng,.cr2,.cr3,.nef,.arw,.orf,.raf,.rw2"
	var settings models.Settings
	err := db.Select("id", "image_extensions").First(&settings).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil
	}
	if err != nil || strings.TrimSpace(settings.ImageExtensions) != legacyDefault {
		return err
	}
	return db.Model(&settings).Where("image_extensions = ?", settings.ImageExtensions).
		Update("image_extensions", DefaultImageExtensions).Error
}

func cleanupDuplicateVideos(db *gorm.DB) error {
	type duplicatePath struct {
		Path   string
		KeepID uint
	}

	var duplicates []duplicatePath
	if err := db.Raw(`
		SELECT path, MAX(id) AS keep_id
		FROM videos
		WHERE deleted_at IS NULL AND path <> ''
		GROUP BY path
		HAVING COUNT(*) > 1
	`).Scan(&duplicates).Error; err != nil {
		return err
	}

	for _, d := range duplicates {
		var duplicateIDs []uint
		if err := db.Raw(`
			SELECT id
			FROM videos
			WHERE path = ? AND deleted_at IS NULL AND id <> ?
		`, d.Path, d.KeepID).Scan(&duplicateIDs).Error; err != nil {
			return err
		}
		if len(duplicateIDs) == 0 {
			continue
		}

		if err := db.Exec(`
			INSERT INTO video_tags(video_id, tag_id)
			SELECT ?, tag_id FROM video_tags WHERE video_id IN ?
			ON CONFLICT DO NOTHING
		`, d.KeepID, duplicateIDs).Error; err != nil {
			return err
		}
		if err := db.Exec(`DELETE FROM video_tags WHERE video_id IN ?`, duplicateIDs).Error; err != nil {
			return err
		}
		if err := db.Unscoped().Where("id IN ?", duplicateIDs).Delete(&models.Video{}).Error; err != nil {
			return err
		}
	}

	return nil
}

// migrateShortFeedLikedTagToColumn 把「短视频喜欢」自动标签的关联转成 is_liked 列值。
//
// 为什么要迁而不是直接删标签：已有用户的库里，"哪些视频/图片被点过喜欢"这个信息
// 当时只存在标签关联里（短视频互动表里也有 liked，但那是手机端状态，主片库这侧
// 只有标签）。直接删标签会让主片库丢掉这个信息。
//
// 只认 automatic_kind='short_feed_liked' 的那一个标签。用户自己建的同名标签
// （历史上可能被 reserveAutomaticTagName 改名成「短视频喜欢（原标签）」）不在
// 范围内，不碰。
func migrateShortFeedLikedTagToColumn(db *gorm.DB) error {
	var tagIDs []uint
	if err := db.Unscoped().Model(&models.Tag{}).
		Where("automatic_kind = ?", "short_feed_liked").
		Pluck("id", &tagIDs).Error; err != nil {
		return err
	}
	if len(tagIDs) == 0 {
		return nil
	}

	// 用传入的句柄开事务，不走包级 Transaction()——后者读全局 DB，而本函数在
	// Init 里跑在 DB 赋值之前，用它会直接 nil 解引用。
	return db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&models.Video{}).
			Where("id IN (?)", tx.Table("video_tags").Select("video_id").Where("tag_id IN ?", tagIDs)).
			Update("is_liked", true).Error; err != nil {
			return err
		}
		if tx.Migrator().HasTable("image_tags") {
			if err := tx.Model(&models.Image{}).
				Where("id IN (?)", tx.Table("image_tags").Select("image_id").Where("tag_id IN ?", tagIDs)).
				Update("is_liked", true).Error; err != nil {
				return err
			}
			if err := tx.Table("image_tags").Where("tag_id IN ?", tagIDs).Delete(nil).Error; err != nil {
				return err
			}
		}
		if err := tx.Table("video_tags").Where("tag_id IN ?", tagIDs).Delete(nil).Error; err != nil {
			return err
		}
		// 偏好表里可能有这个标签自己的分数：点赞时加权加的是"视频当前的标签"，
		// 而投影过的视频身上就带着它。留着会让一个纯投影标签持续影响抽取权重。
		if err := tx.Where("tag_id IN ?", tagIDs).Delete(&models.ShortFeedTagPreference{}).Error; err != nil {
			return err
		}
		// 硬删标签本身：它是应用自己建的投影产物，软删除会让它在标签管理里
		// 以"已删除"的形态卡住同名占用。
		return tx.Unscoped().Where("id IN ?", tagIDs).Delete(&models.Tag{}).Error
	})
}

func ensureVideoPathUniqueIndex(db *gorm.DB) error {
	return db.Exec(`
		CREATE UNIQUE INDEX IF NOT EXISTS idx_videos_path_active
		ON videos(path)
		WHERE deleted_at IS NULL AND path <> ''
	`).Error
}

func ensureImagePathUniqueIndex(db *gorm.DB) error {
	return db.Exec(`
		CREATE UNIQUE INDEX IF NOT EXISTS idx_images_path_active
		ON images(path)
		WHERE deleted_at IS NULL
	`).Error
}

func ensureMediaDetailConstraints(db *gorm.DB) error {
	// 这两条 CHECK 约束在 Postgres 上要靠 ALTER TABLE 补：老库建表时没有它们，
	// 而 pg_constraint 查询 + DO 块是"存在则跳过"的惯用写法。
	//
	// SQLite 走不到也不需要走这条路：约束已经写在模型 tag 里
	// （chk_videos_personal_rating / chk_collection_videos_position），
	// AutoMigrate 建表时就带上了；而 SQLite 本身没有 ALTER TABLE ADD CONSTRAINT，
	// 硬发过去只会得到一句 near "DO": syntax error。
	statements := []string{}
	if db.Dialector.Name() == string(BackendPostgres) {
		statements = append(statements,
			`DO $$ BEGIN
			IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_videos_personal_rating') THEN
				ALTER TABLE videos ADD CONSTRAINT chk_videos_personal_rating
				CHECK (personal_rating IS NULL OR (
					personal_rating >= 0 AND personal_rating <= 10 AND
					personal_rating * 2 = CAST(personal_rating * 2 AS INTEGER)
				));
			END IF;
		END $$`,
			`DO $$ BEGIN
			IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_collection_videos_position') THEN
				ALTER TABLE collection_videos ADD CONSTRAINT chk_collection_videos_position CHECK (position > 0);
			END IF;
		END $$`,
		)
	}
	statements = append(statements,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_media_collections_name_active
		 ON media_collections(normalized_name) WHERE deleted_at IS NULL`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_media_streams_video_index
		 ON media_streams(video_id, stream_index)`,
		`CREATE INDEX IF NOT EXISTS idx_videos_rating_active
		 ON videos(personal_rating DESC, id DESC) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_video_people_person_video
		 ON video_people(person_id, video_id)`,
		// image_people 与 video_people 完全对称（D-015），索引也对称。
		// 这张表没有 CHECK 约束，所以不需要上面那种 Postgres 专属的 DO 块。
		`CREATE INDEX IF NOT EXISTS idx_image_people_person_image
		 ON image_people(person_id, image_id)`,
		`CREATE INDEX IF NOT EXISTS idx_collection_videos_collection_position
		 ON collection_videos(collection_id, position, video_id)`,
		`CREATE INDEX IF NOT EXISTS idx_collection_videos_video
		 ON collection_videos(video_id, collection_id)`,
		`CREATE INDEX IF NOT EXISTS idx_media_streams_video_type
		 ON media_streams(video_id, stream_type)`,
		`CREATE INDEX IF NOT EXISTS idx_video_perceptual_hashes_source
		 ON video_perceptual_hashes(source_size, source_mod_time_ns)`,
	)
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			return err
		}
	}
	return nil
}

func ensureCoreQueryIndexes(db *gorm.DB) {
	statements := []string{
		`CREATE INDEX IF NOT EXISTS idx_videos_directory_active ON videos(directory) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_size_active ON videos(size) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_height_active ON videos(height) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_stale_active ON videos(is_stale) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_score_inputs_active ON videos(play_count, random_play_count, size, id) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_favorite_active ON videos(is_favorite, id) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_watched_active ON videos(is_watched, id) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_watch_progress_active ON videos(watch_position_seconds, id) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_videos_last_played_active ON videos(last_played_at DESC, id DESC) WHERE deleted_at IS NULL AND last_played_at IS NOT NULL`,
		// 片名排序（UI 二期 §2.3）：title_asc 按 (title_sort_key, id) 键集分页。
		`CREATE INDEX IF NOT EXISTS idx_videos_title_sort_active ON videos(title_sort_key, id) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_video_tags_tag_video ON video_tags(tag_id, video_id)`,
		`CREATE INDEX IF NOT EXISTS idx_video_tags_video_tag ON video_tags(video_id, tag_id)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_saved_library_views_name_active ON saved_library_views(name) WHERE deleted_at IS NULL`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_enhancement_tasks_active_source ON video_enhancement_tasks(video_id) WHERE status IN ('queued', 'running', 'cancel_requested')`,
		`CREATE INDEX IF NOT EXISTS idx_enhancement_tasks_queue ON video_enhancement_tasks(created_at, id) WHERE status IN ('queued', 'running', 'cancel_requested')`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			log.Printf("创建查询索引失败: %v sql=%s", err, statement)
		}
	}
}

func ensureImageQueryIndexes(db *gorm.DB) {
	statements := []string{
		`CREATE INDEX IF NOT EXISTS idx_images_directory_active ON images(directory) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_images_size_active ON images(size) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_images_favorite_active ON images(is_favorite) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_images_created_active ON images(created_at DESC, id DESC) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_images_rating_active ON images(personal_rating) WHERE deleted_at IS NULL`,
		// 「拍摄时间」排序键是 COALESCE(taken_at, created_at)，普通列索引服务不了这个表达式，
		// 必须建成表达式索引。taken_at 单列的区间筛选由模型上的 index 标签覆盖。
		`CREATE INDEX IF NOT EXISTS idx_images_taken_sort_active ON images((COALESCE(taken_at, created_at)) DESC, id DESC) WHERE deleted_at IS NULL`,
		`CREATE INDEX IF NOT EXISTS idx_image_tags_image_tag ON image_tags(image_id, tag_id)`,
		`CREATE INDEX IF NOT EXISTS idx_image_tags_tag_image ON image_tags(tag_id, image_id)`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			log.Printf("创建图片查询索引失败: %v sql=%s", err, statement)
		}
	}
}

func ensureAITaggingIndexes(db *gorm.DB) {
	if err := db.Exec(`DROP INDEX IF EXISTS idx_ai_tag_candidate_unique_pending`).Error; err != nil {
		log.Printf("删除旧 AI 标签唯一索引失败: %v", err)
	}
	statements := []string{
		`CREATE INDEX IF NOT EXISTS idx_ai_tag_candidates_video_status ON ai_tag_candidates(video_id, status)`,
		`CREATE INDEX IF NOT EXISTS idx_ai_tag_candidates_matched_status ON ai_tag_candidates(matched_tag_id, status)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_ai_tag_approval_video_tag ON ai_tag_approval_records(video_id, tag_id)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_ai_tag_approval_records_candidate_id ON ai_tag_approval_records(candidate_id)`,
		`CREATE INDEX IF NOT EXISTS idx_ai_tagging_states_status_processed ON ai_tagging_states(status, last_processed_at)`,
		`CREATE INDEX IF NOT EXISTS idx_ai_tag_agent_steps_video_created ON ai_tag_agent_steps(video_id, created_at)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_ai_tag_agent_step_run_round ON ai_tag_agent_steps(video_id, evidence_fingerprint, attempt, round)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_video_visual_fingerprints_video_id ON video_visual_fingerprints(video_id)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_video_same_source_pair ON video_same_source_relations(video_a_id, video_b_id)`,
		`CREATE INDEX IF NOT EXISTS idx_video_same_source_unread ON video_same_source_relations(status, is_unread, updated_at)`,
		`CREATE INDEX IF NOT EXISTS idx_video_same_source_a_status ON video_same_source_relations(video_a_id, status)`,
		`CREATE INDEX IF NOT EXISTS idx_video_same_source_b_status ON video_same_source_relations(video_b_id, status)`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			log.Printf("创建 AI 标签索引失败: %v sql=%s", err, statement)
		}
	}
}

// EnsureImageAITaggingIndexes 与 ensureAITaggingIndexes 同形，只负责图片侧 AI 标签候选表族的
// 显式索引；照片页查询索引归 ensureImageQueryIndexes，两者职责不同，不要合并。
// 导出是因为它建的部分唯一索引 AutoMigrate 表达不了，测试库要建出同样的约束才有保真度。
func EnsureImageAITaggingIndexes(db *gorm.DB) error {
	return db.Transaction(func(tx *gorm.DB) error {
		if !tx.Migrator().HasIndex(&models.ImageAITagCandidate{}, "idx_image_ai_tag_candidates_pending_tag") {
			if err := tx.Exec(`
				UPDATE image_ai_tag_candidates SET status = 'superseded'
				WHERE status = 'pending' AND matched_tag_id IS NOT NULL
				AND id NOT IN (
					SELECT MAX(id) FROM image_ai_tag_candidates
					WHERE status = 'pending' AND matched_tag_id IS NOT NULL
					GROUP BY image_id, matched_tag_id
				)`).Error; err != nil {
				return err
			}
		}
		statements := []string{
			`CREATE INDEX IF NOT EXISTS idx_image_ai_tag_candidates_image_status ON image_ai_tag_candidates(image_id, status)`,
			`CREATE INDEX IF NOT EXISTS idx_image_ai_tag_candidates_matched_status ON image_ai_tag_candidates(matched_tag_id, status)`,
			// 同图同标签 ID 最多一条待审候选；归一化同名的不同标签可并存。
			`CREATE UNIQUE INDEX IF NOT EXISTS idx_image_ai_tag_candidates_pending_tag ON image_ai_tag_candidates(image_id, matched_tag_id) WHERE status = 'pending' AND matched_tag_id IS NOT NULL`,
			`CREATE UNIQUE INDEX IF NOT EXISTS idx_image_ai_tag_approval_image_tag ON image_ai_tag_approval_records(image_id, tag_id)`,
			`CREATE UNIQUE INDEX IF NOT EXISTS idx_image_ai_tag_approval_records_candidate_id ON image_ai_tag_approval_records(candidate_id)`,
			`CREATE INDEX IF NOT EXISTS idx_image_ai_tagging_states_status_processed ON image_ai_tagging_states(status, last_processed_at)`,
		}
		for _, statement := range statements {
			if err := tx.Exec(statement).Error; err != nil {
				return err
			}
		}
		return tx.Exec("DROP INDEX IF EXISTS idx_image_ai_tag_candidates_pending_unique").Error
	})
}

func ensureShortFeedIndexes(db *gorm.DB) {
	statements := []string{
		`CREATE INDEX IF NOT EXISTS idx_short_feed_interactions_favorited_video ON short_feed_interactions(favorited, video_id)`,
		`CREATE INDEX IF NOT EXISTS idx_short_feed_interactions_liked_video ON short_feed_interactions(liked, video_id)`,
		`CREATE INDEX IF NOT EXISTS idx_short_feed_image_interactions_favorited_image ON short_feed_image_interactions(favorited, image_id)`,
		`CREATE INDEX IF NOT EXISTS idx_short_feed_image_interactions_liked_image ON short_feed_image_interactions(liked, image_id)`,
		`CREATE INDEX IF NOT EXISTS idx_short_feed_tag_preferences_score ON short_feed_tag_preferences(score)`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			log.Printf("创建短视频 Feed 索引失败: %v sql=%s", err, statement)
		}
	}
}

func ensureSubtitleSearchIndexes(db *gorm.DB) {
	if err := db.Exec(`CREATE EXTENSION IF NOT EXISTS pg_trgm`).Error; err != nil {
		log.Printf("创建 pg_trgm 扩展失败，字幕搜索仍可用但模糊搜索索引不可用: %v", err)
		return
	}
	if err := db.Exec(`
		CREATE INDEX IF NOT EXISTS idx_subtitle_segments_text_trgm
		ON subtitle_segments
		USING GIN (LOWER(text) gin_trgm_ops)
	`).Error; err != nil {
		log.Printf("创建字幕模糊搜索索引失败，字幕搜索仍可用但可能较慢: %v", err)
	}
}

// Close 关闭数据库连接
func Close() error {
	if DB == nil {
		return nil
	}
	sqlDB, err := DB.DB()
	if err != nil {
		return err
	}
	return sqlDB.Close()
}

// backfillLegacyPlayEvents 把老库里 videos.last_played_at 记的「最后一次播放」
// 补成一条 legacy 播放事件，让升级后的热力图不至于凭空空掉一年。
//
// 幂等靠 NOT EXISTS：该视频只要已经有 legacy 事件就跳过，反复启动不会累积。
// 刻意不按 play_count 合成多条——库里根本没有那些时间点，编出来的日期会让热力图
// 说谎。从没播过（last_played_at 为空）的视频不回填。
// SQL 两个后端通用：不用任何方言函数，时间值全部走参数绑定。
func backfillLegacyPlayEvents(db *gorm.DB) error {
	result := db.Exec(`INSERT INTO play_events (video_id, played_at, source, created_at)
SELECT videos.id, videos.last_played_at, ?, ?
FROM videos
WHERE videos.last_played_at IS NOT NULL
  AND NOT EXISTS (
    SELECT 1 FROM play_events WHERE play_events.video_id = videos.id AND play_events.source = ?
  )`, models.PlayEventSourceLegacy, time.Now(), models.PlayEventSourceLegacy)
	if result.Error != nil {
		return result.Error
	}
	if result.RowsAffected > 0 {
		log.Printf("回填历史播放事件 count=%d", result.RowsAffected)
	}
	return nil
}
