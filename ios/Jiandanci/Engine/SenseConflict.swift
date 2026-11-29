import Foundation

/// 同屏歧义判定。
///
/// 三份实现必须逐条一致：`tools/content/senses.py`（管线）、
/// `prototype/index.html` 的 `sensesConflict`（原型）、本文件（App）。
/// 一致性由 `JiandanciTests/ParityTests` 用管线导出的夹具逐对断言。
///
/// 规则：释义相同 / 互为子串 / 去功能字后字符重合率 ≥ 0.5 或 Jaccard ≥ 0.34 → 冲突。
public enum SenseConflict {

    /// 功能字。去掉它们才能避免「银行 / 行动」这类假冲突。
    static let stopCharacters: Set<Character> = Set(
        "的一了是不在有和与或之人其某等者性化用于以所有为被把将对从向到上下中内外个种些这那也就都很更最而及并即如使让把使们子儿头"
    )

    static let overlapThreshold = 0.5
    static let jaccardThreshold = 0.34

    /// 内容字集合；全是功能字时回退到原串全集（与原型 `cc()` 一致）。
    static func contentCharacters(_ s: String) -> Set<Character> {
        var out = Set<Character>()
        for ch in s where !stopCharacters.contains(ch) { out.insert(ch) }
        return out.isEmpty ? Set(s) : out
    }

    // 出题时会反复判定同一批释义，缓存掉重复的集合构造。
    // NSCache 自身线程安全、内存紧张时自动淘汰，省去手动加锁；
    // Engine 是纯值语义，缓存只是加速，不参与语义，丢失也只是下次重算。
    private static let cache = SendableCharacterCache(countLimit: 20_000)

    static func cachedContentCharacters(_ s: String) -> Set<Character> {
        if let hit = cache.value(for: s) { return hit }
        let value = contentCharacters(s)
        cache.set(value, for: s)
        return value
    }

    public static func conflict(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return true }
        if a == b { return true }
        if a.contains(b) || b.contains(a) { return true }
        let ca = cachedContentCharacters(a)
        let cb = cachedContentCharacters(b)
        var inter = 0
        for ch in ca where cb.contains(ch) { inter += 1 }
        if inter == 0 { return false }
        let di = Double(inter)
        if di / Double(min(ca.count, cb.count)) >= overlapThreshold { return true }
        if di / Double(ca.count + cb.count - inter) >= jaccardThreshold { return true }
        return false
    }

    /// 一组词里是否存在任意一对冲突释义。
    public static func anyConflict(in words: [Word]) -> Bool {
        guard words.count > 1 else { return false }
        for i in 0..<(words.count - 1) {
            for j in (i + 1)..<words.count where conflict(words[i].sense, words[j].sense) {
                return true
            }
        }
        return false
    }
}

/// NSCache 的 Sendable 封装。NSCache 官方文档承诺线程安全，但 Swift 6 不认为它 Sendable；
/// 用 @unchecked Sendable 把并发安全的论证边界收敛在这一个小类里，
/// 调用方（纯函数 Engine）不再需要任何 unsafe 标记或显式锁。
private final class SendableCharacterCache: @unchecked Sendable {
    private let storage = NSCache<NSString, NSArray>()

    init(countLimit: Int) { storage.countLimit = countLimit }

    func value(for key: String) -> Set<Character>? {
        (storage.object(forKey: key as NSString) as? [Character]).map(Set.init)
    }

    func set(_ value: Set<Character>, for key: String) {
        storage.setObject(Array(value) as NSArray, forKey: key as NSString)
    }
}