import Foundation

/// 内容体检：用与管线同一套判定规则随机构局，检查同屏歧义。
/// 与原型 `runQA()` 逐条对齐——窗口 25 词、每局 5 对、逐对判冲突。
public enum ContentAudit {

    public struct BookResult: Sendable {
        public var rounds = 0
        public var failed = 0
        public var ambiguous = 0
    }

    public struct Result: Sendable {
        public var per: [String: BookResult] = [:]
        public var rounds = 0
        public var failed = 0
        public var ambiguous = 0
        public var ms: Double = 0
        public var passed: Bool { failed == 0 && ambiguous == 0 }
    }

    public static let windowSize = 25

    /// - Parameters:
    ///   - wordsByBook: 各词书按学习顺序排好的词表
    ///   - rounds: 压测局数
    ///   - seed: 固定种子让结果可复现；传 nil 用随机种子
    public static func run(wordsByBook: [String: [Word]],
                           rounds: Int = 3000,
                           seed: UInt64? = nil) -> Result {
        let t0 = Date()
        var rng = SeededRandom(seed: seed ?? UInt64.random(in: 0...UInt64.max))
        let ids = wordsByBook.keys.sorted().filter { (wordsByBook[$0]?.count ?? 0) >= SessionPlanner.pairsPerRound }
        var out = Result()
        guard !ids.isEmpty, rounds > 0 else { return out }

        for _ in 0..<rounds {
            let id = ids[min(ids.count - 1, Int(rng.unit() * Double(ids.count)))]
            let rows = wordsByBook[id] ?? []
            let span = max(1, rows.count - windowSize)
            let start = min(max(0, rows.count - 1), Int(rng.unit() * Double(span)))
            let win = Array(rows[start..<min(start + windowSize, rows.count)])
            var p = out.per[id] ?? BookResult()
            p.rounds += 1
            out.rounds += 1
            guard let round = SessionPlanner.makeRound(win, size: SessionPlanner.pairsPerRound, rng: &rng) else {
                p.failed += 1
                out.failed += 1
                out.per[id] = p
                continue
            }
            for a in 0..<round.count {
                for b in (a + 1)..<round.count where SenseConflict.conflict(round[a].sense, round[b].sense) {
                    p.ambiguous += 1
                    out.ambiguous += 1
                }
            }
            out.per[id] = p
        }
        out.ms = (Date().timeIntervalSince(t0) * 1000).rounded()
        return out
    }
}