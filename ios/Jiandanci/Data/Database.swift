import Foundation
import SQLite3

/// 系统 libsqlite3 的薄封装。
///
/// 为什么不用 GRDB：产品定的是「零第三方 SDK、纯离线」，而我们的 schema 只有五张小表、
/// 词库侧还是只读的。直接吃系统库意味着工程零依赖、离线可构建、包体不增，
/// 也省掉 SPM 解析这一步。代价是要自己写绑定/取值，量很小，集中在本文件。
///
/// 连接由 actor 独占，天然满足 Swift 6 严格并发；所有写操作都在事务里。
public actor Database {

    public enum Value: Sendable, Equatable {
        case null
        case int(Int64)
        case real(Double)
        case text(String)

        public var stringValue: String {
            switch self {
            case .null: return ""
            case .int(let v): return String(v)
            case .real(let v): return String(v)
            case .text(let v): return v
            }
        }
        public var intValue: Int {
            switch self {
            case .int(let v): return Int(v)
            case .real(let v): return Int(v)
            case .text(let v): return Int(v) ?? 0
            case .null: return 0
            }
        }
        public var int64Value: Int64 {
            switch self {
            case .int(let v): return v
            case .real(let v): return Int64(v)
            case .text(let v): return Int64(v) ?? 0
            case .null: return 0
            }
        }
        public var doubleValue: Double {
            switch self {
            case .int(let v): return Double(v)
            case .real(let v): return v
            case .text(let v): return Double(v) ?? 0
            case .null: return 0
            }
        }
        public var optionalString: String? {
            if case .null = self { return nil }
            return stringValue
        }
    }

    public struct DBError: Error, CustomStringConvertible {
        public let code: Int32
        public let message: String
        public let sql: String
        public var description: String { "SQLite \(code): \(message) — \(sql.prefix(160))" }
    }

    /// `nonisolated(unsafe)`：deinit 必须能关连接，而 `isolated deinit` 要 iOS 18.4+，
    /// 我们的最低版本是 17.0。安全性由构造保证——deinit 只在没有任何其他引用时运行，
    /// 此刻不可能有并发访问；运行期所有读写仍然被 actor 隔离串行化。
    private nonisolated(unsafe) var handle: OpaquePointer?
    public let path: String

    public init(path: String, readOnly: Bool = false) throws {
        self.path = path
        let flags = readOnly
            ? SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
            : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let db { sqlite3_close(db) }
            throw DBError(code: rc, message: msg, sql: "open \(path)")
        }
        handle = db
        sqlite3_busy_timeout(db, 3000)
        if !readOnly {
            try Self.execRaw(db, "PRAGMA journal_mode=WAL")
            try Self.execRaw(db, "PRAGMA synchronous=NORMAL")
            try Self.execRaw(db, "PRAGMA foreign_keys=ON")
        }
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    // MARK: - 执行

    /// 不依赖 actor 隔离的裸执行，供 init / deinit 使用。
    private static func execRaw(_ db: OpaquePointer, _ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "未知错误"
            sqlite3_free(err)
            throw DBError(code: sqlite3_errcode(db), message: msg, sql: sql)
        }
    }

    public func exec(_ sql: String) throws {
        guard let handle else { throw DBError(code: -1, message: "连接已关闭", sql: sql) }
        try Self.execRaw(handle, sql)
    }

    public func run(_ sql: String, _ params: [Value] = []) throws {
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw DBError(code: rc, message: String(cString: sqlite3_errmsg(handle!)), sql: sql)
        }
    }

    public func query(_ sql: String, _ params: [Value] = []) throws -> [[Value]] {
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        let n = sqlite3_column_count(stmt)
        var rows: [[Value]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw DBError(code: rc, message: String(cString: sqlite3_errmsg(handle!)), sql: sql)
            }
            var row: [Value] = []
            row.reserveCapacity(Int(n))
            for i in 0..<n {
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row.append(.int(sqlite3_column_int64(stmt, i)))
                case SQLITE_FLOAT: row.append(.real(sqlite3_column_double(stmt, i)))
                case SQLITE_NULL: row.append(.null)
                default:
                    let c = sqlite3_column_text(stmt, i)
                    row.append(.text(c.map { String(cString: $0) } ?? ""))
                }
            }
            rows.append(row)
        }
        return rows
    }

    /// 写事务：一批语句要么全成，要么全滚。
    /// 用「语句列表」而不是闭包，是为了让整批都留在 actor 隔离域内，
    /// 不必把连接句柄暴露出去，也天然满足 Swift 6 严格并发。
    public func writeBatch(_ statements: [(sql: String, params: [Value])]) throws {
        guard !statements.isEmpty else { return }
        try exec("BEGIN IMMEDIATE")
        do {
            for s in statements { try run(s.sql, s.params) }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    public var lastInsertRowID: Int64 {
        handle.map { sqlite3_last_insert_rowid($0) } ?? 0
    }

    // MARK: - 私有

    private func prepare(_ sql: String, _ params: [Value]) throws -> OpaquePointer? {
        guard let handle else { throw DBError(code: -1, message: "连接已关闭", sql: sql) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw DBError(code: sqlite3_errcode(handle),
                          message: String(cString: sqlite3_errmsg(handle)), sql: sql)
        }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .null: sqlite3_bind_null(stmt, idx)
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .real(let v): sqlite3_bind_double(stmt, idx, v)
            case .text(let v): sqlite3_bind_text(stmt, idx, v, -1, Self.transient)
            }
        }
        return stmt
    }

    /// `SQLITE_TRANSIENT` 是 C 宏，Swift 导入不到，按定义重建。
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}