import Foundation

/// 用户可改的全部设置。默认值与原型 `DEFAULTS.settings` 逐字一致。
public struct AppSettings: Sendable, Codable, Equatable {

    /// 外观：跟随系统 / 固定亮色 / 固定暗色。
    public enum Theme: String, Sendable, Codable, CaseIterable {
        case system, light, dark
    }

    /// "en-US" / "en-GB"，全局统一口音
    public var accent: String = "en-US"
    /// 点卡即发音
    public var tapToSpeak: Bool = true
    /// 语速 0.5–1.2
    public var rate: Double = 0.85
    public var sound: Bool = true
    /// 静音键下是否仍发音。默认 false = 尊重静音键（课堂/自习刚需，v1 §4.3），
    /// true 时改用 .playback 会话，手机拨到静音也朗读。
    public var ignoreSilentSwitch: Bool = false
    public var dailyNew: Int = 10
    public var dailyReview: Int = 40
    /// 语言 -> 系统音色 identifier，空表示自动优选
    public var voice: [String: String] = [:]
    /// 外观
    public var theme: Theme = .system

    private enum CodingKeys: String, CodingKey {
        case accent, tapToSpeak, rate, sound, ignoreSilentSwitch
        case dailyNew, dailyReview, voice, theme
    }

    public static let `default` = AppSettings()

    public init() {}

    /// 兼容旧版本数据：缺字段就取默认值，坏字段就回退并夹紧，
    /// 绝不因为新增一个设置项把用户整份设置丢掉。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accent = try c.decodeIfPresent(String.self, forKey: .accent) ?? "en-US"
        tapToSpeak = try c.decodeIfPresent(Bool.self, forKey: .tapToSpeak) ?? true
        rate = clamp(try c.decodeIfPresent(Double.self, forKey: .rate) ?? 0.85, 0.5, 1.2)
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? true
        ignoreSilentSwitch = try c.decodeIfPresent(Bool.self, forKey: .ignoreSilentSwitch) ?? false
        dailyNew = clamp(try c.decodeIfPresent(Int.self, forKey: .dailyNew) ?? 10, 5, 50)
        dailyReview = clamp(try c.decodeIfPresent(Int.self, forKey: .dailyReview) ?? 40, 10, 200)
        voice = try c.decodeIfPresent([String: String].self, forKey: .voice) ?? [:]
        theme = try c.decodeIfPresent(Theme.self, forKey: .theme) ?? .system
    }

    /// 从旧版本 / 损坏数据恢复时，逐字段兜底，绝不整体丢弃用户设置。
    public init(partially raw: [String: Any]) {
        var s = AppSettings()
        if let v = raw["accent"] as? String, v == "en-US" || v == "en-GB" { s.accent = v }
        if let v = raw["tapToSpeak"] as? Bool { s.tapToSpeak = v }
        if let v = raw["rate"] as? Double { s.rate = clamp(v, 0.5, 1.2) }
        if let v = raw["sound"] as? Bool { s.sound = v }
        if let v = raw["ignoreSilentSwitch"] as? Bool { s.ignoreSilentSwitch = v }
        if let v = raw["dailyNew"] as? Int { s.dailyNew = clamp(v, 5, 50) }
        if let v = raw["dailyReview"] as? Int { s.dailyReview = clamp(v, 10, 200) }
        if let v = raw["voice"] as? [String: String] { s.voice = v }
        if let v = raw["theme"] as? String, let theme = Theme(rawValue: v) { s.theme = theme }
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