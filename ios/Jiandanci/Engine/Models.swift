import Foundation

/// 毫秒时间戳。用 Double 与原型 JS 的 `Date.now()` 语义逐位对齐，
/// 避免整数截断在 FSRS 间隔上引入偏差。
public typealias Millis = Double

public let kMinute: Millis = 60_000
public let kDay: Millis = 86_400_000

// MARK: - 词书

public struct Book: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let accentHex: String
    public let blurb: String
    public let wordCount: Int
    public let unitCount: Int
    public let senseGroups: Int
    public let displayOrder: Int

    public init(id: String, title: String, subtitle: String, accentHex: String, blurb: String,
                wordCount: Int, unitCount: Int, senseGroups: Int, displayOrder: Int) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.accentHex = accentHex
        self.blurb = blurb
        self.wordCount = wordCount
        self.unitCount = unitCount
        self.senseGroups = senseGroups
        self.displayOrder = displayOrder
    }
}

// MARK: - 词条

public struct Word: Sendable, Hashable, Identifiable {
    public let rowID: Int64
    public let bookID: String
    public let term: String
    public let phonetic: String
    public let sense: String
    public let altSenses: [String]
    public let pos: String
    public let freqRank: Int
    public let senseGroup: Int
    public let unitIndex: Int

    public var id: String { key }
    /// 学习记录的全局主键：换书不清进度。
    public var key: String { bookID + ":" + term }

    public init(rowID: Int64, bookID: String, term: String, phonetic: String, sense: String,
                altSenses: [String], pos: String, freqRank: Int, senseGroup: Int, unitIndex: Int) {
        self.rowID = rowID
        self.bookID = bookID
        self.term = term
        self.phonetic = phonetic
        self.sense = sense
        self.altSenses = altSenses
        self.pos = pos
        self.freqRank = freqRank
        self.senseGroup = senseGroup
        self.unitIndex = unitIndex
    }

    public var phoneticDisplay: String {
        phonetic.isEmpty ? "暂无音标" : "/" + phonetic + "/"
    }
}

public func keyOf(_ book: String, _ term: String) -> String { book + ":" + term }

// MARK: - 评级

/// FSRS 四档。答错永远只记 Again，不扣任何"心心"。
public enum Rating: Int, Sendable, CaseIterable, Codable {
    case again = 1
    case hard = 2
    case good = 3
    case easy = 4

    public var label: String {
        switch self {
        case .again: return "生疏"
        case .hard: return "模糊"
        case .good: return "记得"
        case .easy: return "秒答"
        }
    }

    /// 由真实反应时与错误次数推导，与原型 `attempt()` 逐条一致。
    public static func derive(wrongCount: Int, elapsed: Millis) -> Rating {
        if wrongCount >= 2 { return .again }
        if wrongCount == 1 { return .hard }
        return elapsed < 3000 ? .easy : .good
    }
}

// MARK: - 复习卡片

public struct ReviewCard: Sendable, Hashable, Codable {
    /// 掌握度 0 生疏 / 1 在学 / 2 熟悉 / 3 掌握
    public var state: Int
    /// 稳定度（天）
    public var stability: Double
    /// 难度 1–10
    public var difficulty: Double
    public var due: Millis
    public var reps: Int
    public var lapses: Int
    public var last: Millis
    public var seen: Millis

    public init(state: Int = 0, stability: Double = 0, difficulty: Double = 5, due: Millis = 0,
                reps: Int = 0, lapses: Int = 0, last: Millis = 0, seen: Millis = 0) {
        self.state = state
        self.stability = stability
        self.difficulty = difficulty
        self.due = due
        self.reps = reps
        self.lapses = lapses
        self.last = last
        self.seen = seen
    }

    public static let stateLabels = ["生疏", "在学", "熟悉", "掌握"]
    public var stateLabel: String { Self.stateLabels[min(max(state, 0), 3)] }
}

// MARK: - 复习日志（只追加，唯一不能丢的表）

public struct ReviewLog: Sendable, Hashable {
    public let key: String
    public let rating: Int
    public let elapsed: Millis
    public let at: Millis

    public init(key: String, rating: Int, elapsed: Millis, at: Millis) {
        self.key = key
        self.rating = rating
        self.elapsed = elapsed
        self.at = at
    }
}

// MARK: - 每日统计

public struct DailyStat: Sendable, Hashable {
    public var newCount: Int
    public var reviewCount: Int
    public var rounds: Int
    public var ok: Int
    public var all: Int
    public var ms: Millis

    public init(newCount: Int = 0, reviewCount: Int = 0, rounds: Int = 0,
                ok: Int = 0, all: Int = 0, ms: Millis = 0) {
        self.newCount = newCount
        self.reviewCount = reviewCount
        self.rounds = rounds
        self.ok = ok
        self.all = all
        self.ms = ms
    }
}

public struct Streak: Sendable, Hashable {
    public var count: Int
    public var best: Int
    public var lastDay: String?

    public init(count: Int = 0, best: Int = 0, lastDay: String? = nil) {
        self.count = count
        self.best = best
        self.lastDay = lastDay
    }
}

@inline(__always)
public func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(hi, max(lo, v)) }

/// 与原型 `dayKey()` 一致：本地时区的 yyyy-MM-dd。
public func dayKey(_ date: Date = Date(), calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}