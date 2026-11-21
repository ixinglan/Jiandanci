import Foundation

/// FSRS-lite。参数与原型 `schedule()` / 规划报告 §七 完全一致。
///
/// 目标留存 0.9；DECAY = -0.5，FACTOR = 19/81。
/// 首次复习间隔 2 分钟 / 6 分钟 / 1 天 / 3 天，稳定度种子 0.4 / 0.9 / 2.6 / 5.2。
public enum FSRS {
    public static let decay = -0.5
    public static let factor = 19.0 / 81.0
    public static let targetRetention = 0.9

    public static let firstIntervals: [Millis] = [2 * kMinute, 6 * kMinute, kDay, 3 * kDay]
    public static let stabilitySeeds: [Double] = [0.4, 0.9, 2.6, 5.2]

    public static func retrievability(_ c: ReviewCard, now: Millis) -> Double {
        if c.stability == 0 || c.last == 0 { return 0 }
        let t = max(0, (now - c.last) / kDay)
        return pow(1 + factor * t / c.stability, decay)
    }

    /// 纯函数：不改动传入卡片，返回新卡片。
    public static func schedule(_ c: ReviewCard, rating: Rating, now: Millis) -> ReviewCard {
        var k = c
        k.reps = c.reps + 1
        k.last = now
        if k.seen == 0 { k.seen = now }
        let r = rating.rawValue

        if c.reps == 0 {
            k.difficulty = clamp(5 + Double(3 - r) * 1.1, 1, 10)
            k.stability = stabilitySeeds[r - 1]
            k.state = r == 1 ? 0 : 1
            k.due = now + firstIntervals[r - 1]
            if r == 1 { k.lapses = c.lapses + 1 }
            return k
        }

        if r == 1 {
            k.lapses = c.lapses + 1
            k.state = 0
            k.difficulty = clamp(c.difficulty + 0.7, 1, 10)
            k.stability = clamp(min(c.stability * 0.4, 1.2), 0.25, 3650)
            k.due = now + 2 * kMinute
            return k
        }

        let R = retrievability(c, now: now)
        let hard = r == 2 ? 0.6 : 1.0
        let easy = r == 4 ? 1.3 : 1.0
        let growth = 1 + 2.6 * ((11 - c.difficulty) / 10)
            * pow(max(c.stability, 0.25), -0.2)
            * (exp(0.1 * (1 - R)) - 1) * hard * easy
        k.stability = clamp(c.stability * max(1.05, growth), 0.25, 3650)
        k.difficulty = clamp(c.difficulty + (r == 2 ? 0.35 : r == 4 ? -0.25 : -0.05), 1, 10)
        k.state = k.stability >= 21 ? 3 : k.stability >= 6 ? 2 : 1
        let iv = clamp(k.stability / factor * (pow(targetRetention, 1 / decay) - 1), 0.002, 3650)
        k.due = now + max(2 * kMinute, iv * kDay)
        return k
    }

    /// 人读的"下次复习"文案。
    public static func dueLabel(_ due: Millis, now: Millis) -> String {
        let delta = due - now
        if delta <= 0 { return "现在就该复习" }
        if delta < kMinute { return "不到 1 分钟后" }
        if delta < kDay {
            let m = Int((delta / kMinute).rounded())
            return m < 60 ? "\(m) 分钟后" : "\(m / 60) 小时后"
        }
        let d = Int((delta / kDay).rounded())
        return d < 30 ? "\(d) 天后" : "\(d / 30) 个月后"
    }
}