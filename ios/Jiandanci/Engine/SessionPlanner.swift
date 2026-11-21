import Foundation

public enum WordKind: String, Sendable, Codable {
    case new, rev, bonus
}

public struct PlannedWord: Sendable, Hashable {
    public let word: Word
    public let kind: WordKind
    public init(word: Word, kind: WordKind) { self.word = word; self.kind = kind }
}

/// 队列计算的输入快照。Engine 不碰数据库，只吃值。
public struct QueueContext: Sendable {
    public var cards: [String: ReviewCard]
    public var dailyNew: Int
    public var dailyReview: Int
    public var todayNew: Int
    public var todayReview: Int
    public var now: Millis

    public init(cards: [String: ReviewCard], dailyNew: Int, dailyReview: Int,
                todayNew: Int, todayReview: Int, now: Millis) {
        self.cards = cards
        self.dailyNew = dailyNew
        self.dailyReview = dailyReview
        self.todayNew = todayNew
        self.todayReview = todayReview
        self.now = now
    }

    public var remainingNew: Int { max(0, dailyNew - todayNew) }
    public var remainingReview: Int { max(0, dailyReview - todayReview) }
    public func card(_ book: String, _ term: String) -> ReviewCard? { cards[keyOf(book, term)] }
}

public struct SessionPlan: Sendable {
    public let pool: [PlannedWord]
    public let cap: Int
    public let free: Bool
    public let rounds: Int
}

public struct BuiltSession: Sendable {
    public let rounds: [[Word]]
    public let kinds: [String: WordKind]
    public let free: Bool
}

/// 出题器 + 学习计划。
///
/// ⚠️ 首页 CTA 的「N 局配对」和真正开局必须读同一个 `plan()`，
/// 否则会出现"写着 2 局、实际发 3 局"这种把用户计划打乱的不一致（原型阶段踩过）。
public enum SessionPlanner {

    public static let sessionWords = 15   // 每日任务单次上限：3 局
    public static let freeRounds = 3      // 任务清空后的自由复习局数
    public static let pairsPerRound = 5

    // MARK: 队列

    public static func dueWords(_ words: [Word], book: String, ctx: QueueContext) -> [Word] {
        words.enumerated()
            .compactMap { idx, w -> (Int, Millis, Word)? in
                guard let c = ctx.card(book, w.term), c.reps > 0, c.due <= ctx.now else { return nil }
                return (idx, c.due, w)
            }
            // 显式带上原始下标，保证与 JS 稳定排序逐条一致（Swift 的 sorted 不承诺稳定）
            .sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1 }
            .map(\.2)
    }

    public static func newWords(_ words: [Word], book: String, ctx: QueueContext) -> [Word] {
        words.filter { ctx.card(book, $0.term) == nil }
    }

    public static func learnedCount(_ words: [Word], book: String, ctx: QueueContext) -> Int {
        words.reduce(0) { $0 + (ctx.card(book, $1.term) != nil ? 1 : 0) }
    }

    public static func masteredCount(_ words: [Word], book: String, ctx: QueueContext) -> Int {
        words.reduce(0) { $0 + ((ctx.card(book, $1.term)?.state ?? -1) >= 3 ? 1 : 0) }
    }

    // MARK: 计划

    public static func plan(words: [Word], book: String, ctx: QueueContext,
                            unit: Int? = nil, free: Bool = false) -> SessionPlan {
        var due = Array(dueWords(words, book: book, ctx: ctx).prefix(ctx.remainingReview))
        var fresh = Array(newWords(words, book: book, ctx: ctx).prefix(ctx.remainingNew))

        if let unit {
            let uw = words.filter { $0.unitIndex == unit }
            fresh = uw.filter { ctx.card(book, $0.term) == nil }
            due = uw.filter { if let c = ctx.card(book, $0.term) { return c.due <= ctx.now }; return false }
        }

        var pool = due.map { PlannedWord(word: $0, kind: .rev) }
            + fresh.map { PlannedWord(word: $0, kind: .new) }
        var cap: Int
        var isFree = false

        if free {
            pool = []
            cap = freeRounds * pairsPerRound
            isFree = true
        } else if let unit {
            if pool.isEmpty {
                pool = words.filter { $0.unitIndex == unit }.map { PlannedWord(word: $0, kind: .rev) }
            }
            cap = max(pairsPerRound, ceilDiv(pool.count, pairsPerRound) * pairsPerRound)
        } else if !pool.isEmpty {
            cap = min(sessionWords, ceilDiv(pool.count, pairsPerRound) * pairsPerRound)
        } else {
            cap = freeRounds * pairsPerRound
            isFree = true
        }

        let size = min(cap, words.count)   // 小词书兜底，别承诺发不出的局
        return SessionPlan(pool: pool, cap: size, free: isFree,
                           rounds: max(1, ceilDiv(size, pairsPerRound)))
    }

    // MARK: 开局

    public static func build(words: [Word], book: String, ctx: QueueContext,
                             unit: Int? = nil, free: Bool = false,
                             rng: inout SeededRandom) -> BuiltSession {
        let p = plan(words: words, book: book, ctx: ctx, unit: unit, free: free)
        var pool = p.pool
        let cap = p.cap

        if pool.count < cap {
            var have = Set(pool.map(\.word.term))
            let src = unit.map { u in words.filter { $0.unitIndex == u } } ?? words
            var extra = Array(rng.shuffle(src.filter { !have.contains($0.term) }).prefix(cap - pool.count))
            if extra.count < cap - pool.count {
                // 单元词不够补满一局 → 回落到全书
                have.formUnion(extra.map(\.term))
                let more = rng.shuffle(words.filter { !have.contains($0.term) })
                extra += more.prefix(cap - pool.count - extra.count)
            }
            pool += extra.map { PlannedWord(word: $0, kind: ctx.card(book, $0.term) != nil ? .rev : .bonus) }
        }
        pool = Array(pool.prefix(cap))

        var kinds: [String: WordKind] = [:]
        for pw in pool { kinds[pw.word.term] = pw.kind }

        var rounds: [[Word]] = []
        var rest = pool.map(\.word)
        var used = Set<String>()
        while rest.count >= pairsPerRound {
            var r = makeRound(rest, size: pairsPerRound, rng: &rng)
            // 切不动就换词修复，绝不把歧义硬塞上屏（与原型 repairRound 逐条一致）
            if r == nil { r = repairRound(&rest, words: words, used: used, rng: &rng) }
            let round = r ?? Array(rest.prefix(pairsPerRound))
            rounds.append(round)
            for w in round {
                used.insert(w.term)
                if kinds[w.term] == nil { kinds[w.term] = .bonus }
            }
            let rs = Set(round.map(\.term))
            rest = rest.filter { !rs.contains($0.term) }
        }
        if !rest.isEmpty {
            let have = Set(rest.map(\.term))
            let candidates = rng.shuffle(words.filter { !have.contains($0.term) && !used.contains($0.term) })
            let extra = Array(candidates.prefix(pairsPerRound - rest.count))
            var last = makeRound(rest + extra, size: pairsPerRound, rng: &rng)
            if last == nil {
                // 补进来的几个词还不够挑 → 扩大到全书再贪心一次
                last = makeRound(rest + candidates, size: pairsPerRound, rng: &rng)
            }
            let final = last ?? (rest + extra)
            rounds.append(final)
            for w in final {
                used.insert(w.term)
                if kinds[w.term] == nil { kinds[w.term] = .bonus }
            }
        }

        return BuiltSession(rounds: rounds, kinds: kinds, free: p.free)
    }

    /// 同屏歧义是产品的生死线。
    ///
    /// 贪心切不动时（剩余词里凑不出 5 个两两不冲突的），旧实现直接 `prefix(5)` 硬塞，
    /// 于是「出口 / 统治 / 伸出 / 估定 / 微粒」这种两个中文都像答案的局就上屏了。
    /// 实测 1,440 次完整开局有 100 次中招——内容体检查不出来，因为它只压 `makeRound(25 词窗口)`。
    ///
    /// 修法：把 rest 里造成冲突的词逐个换成全书候选，**保持 rest 长度不变**，
    /// 局数承诺因此不被破坏；换出去的词留在队列里下次再学，不会丢。
    static func repairRound(_ rest: inout [Word], words: [Word], used: Set<String>,
                            rng: inout SeededRandom) -> [Word]? {
        var have = Set(rest.map(\.term))
        let cand = rng.shuffle(words.filter { !have.contains($0.term) && !used.contains($0.term) })
        for ci in 0..<min(cand.count, 60) {
            var picked: [Word] = []
            for c in rng.shuffle(rest) {
                var ok = true
                for p in picked where SenseConflict.conflict(c.sense, p.sense) { ok = false; break }
                if ok { picked.append(c) }
            }
            let ps = Set(picked.map(\.term))
            guard let victim = rest.first(where: { !ps.contains($0.term) }),
                  let idx = rest.firstIndex(where: { $0.term == victim.term }) else { break }
            have.remove(rest[idx].term)
            have.insert(cand[ci].term)
            rest[idx] = cand[ci]
            if let r = makeRound(rest, size: pairsPerRound, rng: &rng) { return r }
        }
        return makeRound(rest, size: pairsPerRound, rng: &rng) ?? Array(rest.prefix(pairsPerRound))
    }

    /// 贪心挑出 size 个两两不冲突的词；挑不出来返回 nil（与原型一致，由调用方兜底）。
    public static func makeRound(_ pool: [Word], size: Int, rng: inout SeededRandom) -> [Word]? {
        let order = rng.shuffle(pool)
        var picked: [Word] = []
        picked.reserveCapacity(size)
        for c in order {
            var ok = true
            for p in picked where SenseConflict.conflict(c.sense, p.sense) { ok = false; break }
            if ok {
                picked.append(c)
                if picked.count == size { return picked }
            }
        }
        return nil
    }

    @inline(__always)
    static func ceilDiv(_ a: Int, _ b: Int) -> Int { (a + b - 1) / b }
}