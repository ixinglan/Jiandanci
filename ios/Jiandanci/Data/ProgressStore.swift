import Foundation

/// 用户进度库。与只读词库分库，词库升级不会碰用户数据。
///
/// 铁律：`logs` 只追加，是唯一不能丢的表——FSRS 状态可以由日志重放重建，
/// 日志丢了就真丢了。所有写入走单事务，杀进程不会留下半截状态。
public actor ProgressStore {

    /// 一次原子提交。结算一局时把卡片、日志、日统计、连胜、生词本一起落库。
    public struct Write: Sendable {
        public var cards: [String: ReviewCard] = [:]
        public var logs: [ReviewLog] = []
        public var daily: [String: DailyStat] = [:]
        public var streak: Streak?
        public var starAdd: Set<String> = []
        public var starRemove: Set<String> = []
        public var settings: AppSettings?
        public var activeBook: String?

        public init() {}
        public var isEmpty: Bool {
            cards.isEmpty && logs.isEmpty && daily.isEmpty && streak == nil
                && starAdd.isEmpty && starRemove.isEmpty && settings == nil && activeBook == nil
        }
    }

    /// 与原型一致：日志滚动保留最近 4000 条。
    public static let logCap = 4000
    static let schemaVersion: Int32 = 1

    private let db: Database
    public let fileURL: URL

    public init(directory: URL? = nil) throws {
        let dir: URL
        if let directory {
            dir = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            dir = base.appendingPathComponent("Jiandanci", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("progress.sqlite")
        db = try Database(path: fileURL.path)
    }

    /// 建表 + 迁移。`user_version` 是唯一的版本真相。
    public func migrate() async throws {
        let rows = try await db.query("PRAGMA user_version")
        let current = Int32(rows.first?.first?.intValue ?? 0)
        guard current < Self.schemaVersion else { return }
        try await db.writeBatch([
            ("""
             CREATE TABLE IF NOT EXISTS cards(
               key TEXT PRIMARY KEY, state INTEGER NOT NULL, stability REAL NOT NULL,
               difficulty REAL NOT NULL, due REAL NOT NULL, reps INTEGER NOT NULL,
               lapses INTEGER NOT NULL, last REAL NOT NULL, seen REAL NOT NULL)
             """, []),
            ("CREATE INDEX IF NOT EXISTS idx_cards_due ON cards(due)", []),
            ("""
             CREATE TABLE IF NOT EXISTS logs(
               id INTEGER PRIMARY KEY AUTOINCREMENT, key TEXT NOT NULL,
               rating INTEGER NOT NULL, elapsed REAL NOT NULL, at REAL NOT NULL)
             """, []),
            ("CREATE INDEX IF NOT EXISTS idx_logs_key ON logs(key)", []),
            ("CREATE TABLE IF NOT EXISTS starred(key TEXT PRIMARY KEY, at REAL NOT NULL)", []),
            ("""
             CREATE TABLE IF NOT EXISTS daily(
               day TEXT PRIMARY KEY, n INTEGER NOT NULL, r INTEGER NOT NULL,
               rounds INTEGER NOT NULL, ok INTEGER NOT NULL, total INTEGER NOT NULL, ms REAL NOT NULL)
             """, []),
            ("CREATE TABLE IF NOT EXISTS streak(id INTEGER PRIMARY KEY CHECK(id=1), count INTEGER NOT NULL, best INTEGER NOT NULL, last_day TEXT)", []),
            ("CREATE TABLE IF NOT EXISTS kv(key TEXT PRIMARY KEY, value TEXT NOT NULL)", []),
            ("PRAGMA user_version=\(Self.schemaVersion)", []),
        ])
    }

    // MARK: - 读

    public func snapshot() async throws -> ProgressSnapshot {
        var s = ProgressSnapshot()

        for r in try await db.query("SELECT key,state,stability,difficulty,due,reps,lapses,last,seen FROM cards") {
            s.cards[r[0].stringValue] = ReviewCard(
                state: r[1].intValue, stability: r[2].doubleValue, difficulty: r[3].doubleValue,
                due: r[4].doubleValue, reps: r[5].intValue, lapses: r[6].intValue,
                last: r[7].doubleValue, seen: r[8].doubleValue)
        }
        for r in try await db.query("SELECT key FROM starred") { s.starred.insert(r[0].stringValue) }
        for r in try await db.query("SELECT day,n,r,rounds,ok,total,ms FROM daily") {
            s.daily[r[0].stringValue] = DailyStat(
                newCount: r[1].intValue, reviewCount: r[2].intValue, rounds: r[3].intValue,
                ok: r[4].intValue, all: r[5].intValue, ms: r[6].doubleValue)
        }
        if let r = try await db.query("SELECT count,best,last_day FROM streak WHERE id=1").first {
            s.streak = Streak(count: r[0].intValue, best: r[1].intValue, lastDay: r[2].optionalString)
        }
        let kv = try await db.query("SELECT key,value FROM kv")
        for r in kv {
            let k = r[0].stringValue
            if k == "activeBook" { s.activeBook = r[1].stringValue }
            if k == "settings", let data = r[1].stringValue.data(using: .utf8) {
                if let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
                    s.settings = decoded
                } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    s.settings = AppSettings(partially: obj)
                }
            }
        }
        return s
    }

    public func logs(limit: Int = 200) async throws -> [ReviewLog] {
        try await db.query(
            "SELECT key,rating,elapsed,at FROM logs ORDER BY id DESC LIMIT ?", [.int(Int64(limit))]
        ).map { ReviewLog(key: $0[0].stringValue, rating: $0[1].intValue,
                          elapsed: $0[2].doubleValue, at: $0[3].doubleValue) }
    }

    public func logCount() async throws -> Int {
        try await db.query("SELECT COUNT(*) FROM logs").first?.first?.intValue ?? 0
    }

    // MARK: - 写

    public func commit(_ w: Write) async throws {
        guard !w.isEmpty else { return }
        var stmts: [(sql: String, params: [Database.Value])] = []

        for (key, c) in w.cards.sorted(by: { $0.key < $1.key }) {
            stmts.append(("""
                INSERT INTO cards(key,state,stability,difficulty,due,reps,lapses,last,seen)
                VALUES(?,?,?,?,?,?,?,?,?)
                ON CONFLICT(key) DO UPDATE SET state=excluded.state, stability=excluded.stability,
                  difficulty=excluded.difficulty, due=excluded.due, reps=excluded.reps,
                  lapses=excluded.lapses, last=excluded.last, seen=excluded.seen
                """, [.text(key), .int(Int64(c.state)), .real(c.stability), .real(c.difficulty),
                      .real(c.due), .int(Int64(c.reps)), .int(Int64(c.lapses)), .real(c.last), .real(c.seen)]))
        }
        for l in w.logs {
            stmts.append(("INSERT INTO logs(key,rating,elapsed,at) VALUES(?,?,?,?)",
                          [.text(l.key), .int(Int64(l.rating)), .real(l.elapsed), .real(l.at)]))
        }
        if !w.logs.isEmpty {
            stmts.append(("""
                DELETE FROM logs WHERE id NOT IN (SELECT id FROM logs ORDER BY id DESC LIMIT ?)
                """, [.int(Int64(Self.logCap))]))
        }
        for (day, d) in w.daily.sorted(by: { $0.key < $1.key }) {
            stmts.append(("""
                INSERT INTO daily(day,n,r,rounds,ok,total,ms) VALUES(?,?,?,?,?,?,?)
                ON CONFLICT(day) DO UPDATE SET n=excluded.n, r=excluded.r, rounds=excluded.rounds,
                  ok=excluded.ok, total=excluded.total, ms=excluded.ms
                """, [.text(day), .int(Int64(d.newCount)), .int(Int64(d.reviewCount)),
                      .int(Int64(d.rounds)), .int(Int64(d.ok)), .int(Int64(d.all)), .real(d.ms)]))
        }
        if let st = w.streak {
            stmts.append(("""
                INSERT INTO streak(id,count,best,last_day) VALUES(1,?,?,?)
                ON CONFLICT(id) DO UPDATE SET count=excluded.count, best=excluded.best, last_day=excluded.last_day
                """, [.int(Int64(st.count)), .int(Int64(st.best)),
                      st.lastDay.map { Database.Value.text($0) } ?? .null]))
        }
        let now = Date().timeIntervalSince1970 * 1000
        for key in w.starAdd.sorted() {
            stmts.append(("INSERT OR IGNORE INTO starred(key,at) VALUES(?,?)", [.text(key), .real(now)]))
        }
        for key in w.starRemove.sorted() {
            stmts.append(("DELETE FROM starred WHERE key=?", [.text(key)]))
        }
        if let settings = w.settings {
            let data = (try? JSONEncoder().encode(settings)) ?? Data()
            stmts.append(("INSERT INTO kv(key,value) VALUES('settings',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                          [.text(String(decoding: data, as: UTF8.self))]))
        }
        if let book = w.activeBook {
            stmts.append(("INSERT INTO kv(key,value) VALUES('activeBook',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                          [.text(book)]))
        }
        try await db.writeBatch(stmts)
    }

    /// 清空全部学习痕迹。词库不动。
    public func reset() async throws {
        try await db.writeBatch([
            ("DELETE FROM cards", []), ("DELETE FROM logs", []), ("DELETE FROM starred", []),
            ("DELETE FROM daily", []), ("DELETE FROM streak", []), ("DELETE FROM kv", []),
            ("DELETE FROM sqlite_sequence WHERE name='logs'", []),
        ])
    }

    // MARK: - 导出

    /// 与原型「导出 JSON」同构，方便用户迁移，也方便内测收数据。
    public func exportJSON(lexiconTotal: Int) async throws -> Data {
        let s = try await snapshot()
        let recent = try await logs(limit: Self.logCap)
        var obj: [String: Any] = [
            "app": "简单词",
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "schemaVersion": Int(Self.schemaVersion),
            "lexiconWords": lexiconTotal,
            "activeBook": s.activeBook,
            "streak": ["count": s.streak.count, "best": s.streak.best, "lastDay": s.streak.lastDay as Any],
            "starred": Array(s.starred).sorted(),
        ]
        obj["settings"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s.settings))
        obj["cards"] = s.cards.mapValues { c -> [String: Any] in
            ["state": c.state, "stability": c.stability, "difficulty": c.difficulty, "due": c.due,
             "reps": c.reps, "lapses": c.lapses, "last": c.last, "seen": c.seen]
        }
        obj["daily"] = s.daily.mapValues { d -> [String: Any] in
            ["n": d.newCount, "r": d.reviewCount, "rounds": d.rounds, "ok": d.ok, "all": d.all, "ms": d.ms]
        }
        obj["logs"] = recent.reversed().map { l -> [String: Any] in
            ["key": l.key, "rating": l.rating, "elapsed": l.elapsed, "at": l.at]
        }
        return try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    }
}