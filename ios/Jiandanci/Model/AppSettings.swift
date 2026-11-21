import Foundation

/// 用户可改的全部设置。默认值与原型 `DEFAULTS.settings` 逐字一致。
public struct AppSettings: Sendable, Codable, Equatable {
    /// "en-US" / "en-GB"，全局统一口音
    public var accent: String = "en-US"
    /// 点卡即发音
    public var tapToSpeak: Bool = true
    /// 语速 0.5–1.2
    public var rate: Double = 0.85
    public var sound: Bool = true
    public var dailyNew: Int = 10
    public var dailyReview: Int = 40
    /// 语言 -> 系统音色 identifier，空表示自动优选
    public var voice: [String: String] = [:]

    public static let `default` = AppSettings()

    public init() {}

    /// 从旧版本 / 损坏数据恢复时，逐字段兜底，绝不整体丢弃用户设置。
    public init(partially raw: [String: Any]) {
        var s = AppSettings()
        if let v = raw["accent"] as? String, v == "en-US" || v == "en-GB" { s.accent = v }
        if let v = raw["tapToSpeak"] as? Bool { s.tapToSpeak = v }
        if let v = raw["rate"] as? Double { s.rate = clamp(v, 0.5, 1.2) }
        if let v = raw["sound"] as? Bool { s.sound = v }
        if let v = raw["dailyNew"] as? Int { s.dailyNew = clamp(v, 5, 50) }
        if let v = raw["dailyReview"] as? Int { s.dailyReview = clamp(v, 10, 200) }
        if let v = raw["voice"] as? [String: String] { s.voice = v }
        self = s
    }
}

/// 一次开局前的完整进度快照。App 内存里持有它，写操作同步落库。
public struct ProgressSnapshot: Sendable {
    public var cards: [String: ReviewCard] = [:]
    public var starred: Set<String> = []
    public var daily: [String: DailyStat] = [:]
    public var streak = Streak(count: 0, best: 0, lastDay: nil)
    public var settings = AppSettings.default
    public var activeBook: String = "cet4"

    public init() {}

    public func stat(_ day: String) -> DailyStat {
        daily[day] ?? DailyStat(newCount: 0, reviewCount: 0, rounds: 0, ok: 0, all: 0, ms: 0)
    }
}