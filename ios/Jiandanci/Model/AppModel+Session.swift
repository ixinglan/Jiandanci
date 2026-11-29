import Foundation
import UIKit

/// 一局配对的全部实时状态。纯值，便于测试与快照恢复。
public struct LiveSession: Sendable {
    public var book: String
    public var rounds: [[Word]]
    public var kinds: [String: WordKind]
    public var index: Int = 0
    public var ok = 0
    public var all = 0
    public var combo = 0
    public var best = 0
    public var startedAt: Millis
    public var free: Bool

    /// 本局内每个词拿到的最好评级（取最小值，与原型一致）
    public var ratings: [String: Int] = [:]
    public var wrongs: [String: Int] = [:]
    /// 首次注视时刻 = 反应时起点。少了它，一次答对永远算 0ms → 全判「秒答」。
    public var firstLook: [String: Millis] = [:]
    public var learned: [String] = []

    public var leftOrder: [Word] = []
    public var rightOrder: [Word] = []
    public var matched: Set<String> = []
    public var selEn: String?
    public var selZh: String?
    public var locked = false
    /// 正在抖动的两张卡（答错反馈）
    public var badPair: (en: String, zh: String)?
    /// 正在发绿光的两张卡（答对反馈）
    public var goodPair: (en: String, zh: String)?

    public var round: [Word] { rounds[index] }
    public var isLastRound: Bool { index >= rounds.count - 1 }
    public var remaining: Int { round.count - matched.count }
}

public struct SessionResult: Sendable, Identifiable {
    public var id = UUID()
    public var book: String
    public var rounds: Int
    public var ok: Int
    public var all: Int
    public var best: Int
    public var ms: Millis
    public var learned: [String]
    public var ratings: [String: Int]
    public var streak: Int
    public var partial: Bool

    public var accuracy: Double { all > 0 ? Double(ok) / Double(all) : 0 }
    public var title: String {
        if partial { return "这一轮先存下来了" }
        return (ok == all && all > 0) ? "全对，漂亮！" : "这一轮完成了"
    }
}

public enum Screen: String, Sendable, CaseIterable {
    case home, books, progress, settings
}

extension AppModel {

    public var todayKey: String { dayKey() }

    public func todayStat() -> DailyStat { progress.stat(todayKey) }

    public var session: LiveSession? {
        get { _session }
        set { _session = newValue }
    }

    // MARK: - 开局

    /// 首页 CTA 与真正开局读同一个 `SessionPlanner.plan`，
    /// 杜绝「写着 2 局、实际发 3 局」（原型阶段踩过的坑）。
    public func plannedSession(unit: Int? = nil, free: Bool = false) -> SessionPlan {
        let book = progress.activeBook
        return SessionPlanner.plan(words: lexicon.words(book), book: book,
                                   ctx: queueContext(), unit: unit, free: free)
    }

    public func queueContext(now: Millis = Date().timeIntervalSince1970 * 1000) -> QueueContext {
        let t = todayStat()
        return QueueContext(cards: progress.cards,
                            dailyNew: progress.settings.dailyNew,
                            dailyReview: progress.settings.dailyReview,
                            todayNew: t.newCount, todayReview: t.reviewCount, now: now)
    }

    public func startSession(book: String? = nil, unit: Int? = nil, free: Bool = false) async {
        let id = book ?? progress.activeBook
        let words = lexicon.words(id)
        guard words.count >= SessionPlanner.pairsPerRound else {
            toast("这本词书词条不足，暂时无法练习", .bad)
            return
        }
        if id != progress.activeBook { await switchBook(id) }

        var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
        let built = SessionPlanner.build(words: words, book: id, ctx: queueContext(),
                                         unit: unit, free: free, rng: &rng)
        guard !built.rounds.isEmpty else {
            toast("没有可练习的词", .bad)
            return
        }
        var s = LiveSession(book: id, rounds: built.rounds, kinds: built.kinds,
                            startedAt: Date().timeIntervalSince1970 * 1000, free: built.free)
        dealRound(&s, rng: &rng)
        session = s
        lastResult = nil
        showResult = false
        showMatch = true
        speech.stop()
    }

    /// 两列**独立**洗牌——左右顺序不能相关，否则位置本身就是答案。
    private func dealRound(_ s: inout LiveSession, rng: inout SeededRandom) {
        let round = s.rounds[s.index]
        s.leftOrder = rng.shuffle(round)
        s.rightOrder = rng.shuffle(round)
        s.matched = []
        s.selEn = nil
        s.selZh = nil
        s.locked = false
        s.badPair = nil
        s.goodPair = nil
    }

    // MARK: - 点卡

    public func pickEn(_ term: String) async {
        guard var s = session, !s.locked, !s.matched.contains(term) else { return }
        SoundFX.shared.tap()
        let key = keyOf(s.book, term)
        if s.firstLook[key] == nil { s.firstLook[key] = Date().timeIntervalSince1970 * 1000 }
        if progress.settings.tapToSpeak, let w = s.leftOrder.first(where: { $0.term == term }) {
            speech.speak(w.term, key: key)
        }
        s.selEn = term
        session = s
        if s.selZh != nil { await attempt() }
    }

    public func pickZh(_ term: String) async {
        guard var s = session, !s.locked, !s.matched.contains(term) else { return }
        SoundFX.shared.tap()
        // 先点中文、再点英文是完全合法的操作顺序。反应时起点必须在「任一侧第一次点中」
        // 时记录，否则先点中文时 elapsed ≈ 0，会被一律判成「秒答」，错误拉长 FSRS 间隔。
        let key = keyOf(s.book, term)
        if s.firstLook[key] == nil { s.firstLook[key] = Date().timeIntervalSince1970 * 1000 }
        s.selZh = term
        session = s
        if s.selEn != nil { await attempt() }
    }

    public func clearSelection() {
        guard var s = session else { return }
        s.selEn = nil
        s.selZh = nil
        session = s
    }

    // MARK: - 判定

    private func attempt() async {
        guard var s = session, let en = s.selEn, let zh = s.selZh else { return }
        let correct = en == zh
        let key = keyOf(s.book, en)
        let now = Date().timeIntervalSince1970 * 1000
        s.all += 1
        bumpToday { $0.all += 1 }

        if correct {
            s.locked = true
            let wrongs = s.wrongs[key] ?? 0
            let elapsed = now - (s.firstLook[key] ?? now)
            let rating = Rating.derive(wrongCount: wrongs, elapsed: elapsed)
            s.ok += 1
            bumpToday { $0.ok += 1 }
            s.combo += 1
            s.best = max(s.best, s.combo)
            s.goodPair = (en, zh)
            s.selEn = nil
            s.selZh = nil
            session = s

            if s.combo > 0 && s.combo % 5 == 0 {
                SoundFX.shared.combo(s.combo)
                toast("\(s.combo) 连击", .ok)
            } else {
                SoundFX.shared.good(s.combo)
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()

            await applyRating(book: s.book, term: en, rating: rating, elapsed: elapsed)

            try? await Task.sleep(nanoseconds: 330_000_000)
            guard var s2 = session, s2.goodPair?.en == en else { return }
            s2.matched.insert(en)
            s2.goodPair = nil
            s2.locked = false
            session = s2
            if s2.matched.count >= s2.round.count { await roundDone() }
        } else {
            // 答错：不扣任何「心心」，只断连击 + 记一次 Again 倾向
            s.locked = true
            s.combo = 0
            s.wrongs[key, default: 0] += 1
            if s.firstLook[key] == nil { s.firstLook[key] = now }
            s.badPair = (en, zh)
            session = s
            SoundFX.shared.bad()
            UINotificationFeedbackGenerator().notificationOccurred(.error)

            try? await Task.sleep(nanoseconds: 440_000_000)
            guard var s2 = session, s2.badPair?.en == en else { return }
            s2.badPair = nil
            s2.selEn = nil
            s2.selZh = nil
            s2.locked = false
            session = s2
        }
    }

    // MARK: - 评级落库

    private func applyRating(book: String, term: String, rating: Rating, elapsed: Millis) async {
        let key = keyOf(book, term)
        let now = Date().timeIntervalSince1970 * 1000
        let prev = progress.cards[key] ?? ReviewCard()
        let wasNew = progress.cards[key] == nil
        let next = FSRS.schedule(prev, rating: rating, now: now)
        progress.cards[key] = next

        var t = todayStat()
        if wasNew { t.newCount += 1 } else { t.reviewCount += 1 }
        progress.daily[todayKey] = t

        var w = ProgressStore.Write()
        w.cards = [key: next]
        w.logs = [ReviewLog(key: key, rating: rating.rawValue, elapsed: elapsed, at: now)]
        w.daily = [todayKey: t]

        if rating == .again {
            progress.starred.insert(key)
            w.starAdd = [key]
        } else if rating.rawValue >= 3, progress.starred.contains(key), next.stability >= 2 {
            // 原型判的是「稳定度 ≥ 2 天」，不是 state——记牢了才移出生词本
            progress.starred.remove(key)
            w.starRemove = [key]
        }

        if var s = session {
            if let old = s.ratings[key] { s.ratings[key] = min(old, rating.rawValue) }
            else { s.ratings[key] = rating.rawValue }
            if !s.learned.contains(key) { s.learned.append(key) }
            session = s
        }
        bumpStreak(write: &w)
        await persist(w)
    }

    private func bumpStreak(write: inout ProgressStore.Write) {
        let k = todayKey
        if progress.streak.lastDay == k { return }
        let yesterday = dayKey(Date(timeIntervalSinceNow: -86_400))
        var st = progress.streak
        st.count = (st.lastDay == yesterday) ? st.count + 1 : 1
        st.lastDay = k
        st.best = max(st.best, st.count)
        progress.streak = st
        write.streak = st
        SoundFX.shared.streak()
    }

    private func bumpToday(_ mutate: (inout DailyStat) -> Void) {
        var t = todayStat()
        mutate(&t)
        progress.daily[todayKey] = t
    }

    // MARK: - 局间流转

    private func roundDone() async {
        bumpToday { $0.rounds += 1 }
        var w = ProgressStore.Write()
        w.daily = [todayKey: todayStat()]
        await persist(w)
        SoundFX.shared.round()
        roundFlash = true
        try? await Task.sleep(nanoseconds: 880_000_000)
        roundFlash = false
        guard var s = session else { return }
        if !s.isLastRound {
            s.index += 1
            var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
            dealRound(&s, rng: &rng)
            session = s
        } else {
            await finishSession()
        }
    }

    public func finishSession() async {
        guard let s = session else { return }
        let ms = Date().timeIntervalSince1970 * 1000 - s.startedAt
        var t = todayStat()
        t.ms += ms
        progress.daily[todayKey] = t
        var w = ProgressStore.Write()
        w.daily = [todayKey: t]
        await persist(w)

        lastResult = SessionResult(book: s.book, rounds: s.rounds.count, ok: s.ok, all: s.all,
                                   best: s.best, ms: ms, learned: s.learned, ratings: s.ratings,
                                   streak: progress.streak.count, partial: false)
        session = nil
        speech.stop()
        SoundFX.shared.finish()
        showMatch = false
        showResult = true
    }

    public func skipRound() async {
        guard let s = session, !s.locked else { return }
        let round = s.round
        for w in round where s.ratings[keyOf(s.book, w.term)] == nil {
            await applyRating(book: s.book, term: w.term, rating: .hard, elapsed: 0)
        }
        toast("已跳过，按模糊安排复习", .ok)
        guard let s2 = session else { return }
        if !s2.isLastRound {
            var s3 = s2
            s3.index += 1
            var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
            dealRound(&s3, rng: &rng)
            session = s3
        } else {
            await finishSession()
        }
    }

    /// Esc / 返回：选了一半先取消选择，再按一次才退出整局。
    public func backOrExit() async {
        guard let s = session else { showMatch = false; return }
        if s.selEn != nil || s.selZh != nil {
            clearSelection()
            return
        }
        await exitSession()
    }

    public func exitSession() async {
        // 答对/答错动画锁定期（330ms/440ms）内退出，会把刚配对完的局误记成「提前退出」。
        // View 层已 disabled，这里再兜底一次。
        guard let s = session, !s.locked else { return }
        speech.stop()
        if !s.learned.isEmpty {
            let ms = Date().timeIntervalSince1970 * 1000 - s.startedAt
            var t = todayStat()
            t.ms += ms
            progress.daily[todayKey] = t
            var w = ProgressStore.Write()
            w.daily = [todayKey: t]
            await persist(w)
            lastResult = SessionResult(book: s.book, rounds: s.index + 1, ok: s.ok, all: s.all,
                                       best: s.best, ms: ms, learned: s.learned, ratings: s.ratings,
                                       streak: progress.streak.count, partial: true)
            session = nil
            showMatch = false
            showResult = true
        } else {
            session = nil
            showMatch = false
        }
    }

    // MARK: - 生词本 / 词卡

    public func toggleStar(_ key: String) async {
        var w = ProgressStore.Write()
        if progress.starred.contains(key) {
            progress.starred.remove(key)
            w.starRemove = [key]
        } else {
            progress.starred.insert(key)
            w.starAdd = [key]
        }
        await persist(w)
    }

    public func speakWord(_ word: Word) {
        speech.speak(word.term, key: word.key)
    }
}