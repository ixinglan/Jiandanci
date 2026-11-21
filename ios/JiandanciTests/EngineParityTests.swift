import XCTest
@testable import Jiandanci

/// 跨语言一致性闸门。
///
/// 夹具由 `node tools/qa/export_parity.mjs` 从**原型源码原样抽取**的纯函数生成，
/// 释义判定还请 Python 管线当了第二裁判（导出时 0 分歧）。
/// 这里逐条断言 Swift 与它们一致——三份实现只要有一份飘了，测试就红。
final class EngineParityTests: XCTestCase {

    // MARK: - 夹具模型

    struct SenseFixture: Decodable {
        struct Pair: Decodable { let a: String; let b: String; let js: Bool; let py: Bool }
        let count: Int
        let pairs: [Pair]
    }

    /// 原型 JS 的卡片字段名（st/s/d/...），刻意不改成 Swift 风格，
    /// 这样夹具与原型逐字对应，读起来不需要翻译。
    struct JCard: Decodable {
        let st: Int; let s: Double; let d: Double; let due: Double
        let reps: Int; let lapses: Int; let last: Double; let seen: Double
        var swift: ReviewCard {
            ReviewCard(state: st, stability: s, difficulty: d, due: due,
                       reps: reps, lapses: lapses, last: last, seen: seen)
        }
    }

    struct FSRSFixture: Decodable {
        struct Step: Decodable {
            let rating: Int; let now: Double; let before: JCard
            let retrievability: Double; let out: JCard
        }
        struct Case: Decodable { let id: String; let start: JCard; let steps: [Step] }
        let count: Int
        let cases: [Case]
    }

    struct PlanFixture: Decodable {
        struct CompactCard: Decodable { let due: Double; let reps: Int; let st: Int }
        struct PoolEntry: Decodable { let term: String; let kind: String }
        struct Expect: Decodable {
            let cap: Int; let free: Bool; let rounds: Int
            let learned: Int; let mastered: Int; let pool: [PoolEntry]
        }
        struct Case: Decodable {
            let id: String; let book: String; let name: String
            let unit: Int?; let free: Bool; let now: Double
            let dailyNew: Int; let dailyReview: Int; let todayNew: Int; let todayReview: Int
            let cards: [String: CompactCard]
            let expect: Expect
        }
        let count: Int
        let cases: [Case]
    }

    struct OrderFixture: Decodable {
        struct Book: Decodable {
            let id: String; let title: String; let count: Int; let units: Int; let groups: Int
            let terms: [String]; let unitsOf: [Int]; let senses: [String]
        }
        let books: [Book]
    }

    // MARK: - 工具

    private func fixture<T: Decodable>(_ name: String, as: T.Type) throws -> T {
        let bundle = Bundle(for: type(of: self))
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json"),
                                "测试包里找不到 \(name).json，先跑 node tools/qa/export_parity.mjs")
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    /// 相对误差。due 是 1e12 量级的毫秒时间戳，绝对容差没有意义。
    private func relErr(_ got: Double, _ want: Double) -> Double {
        abs(got - want) / max(1.0, abs(want))
    }

    private func assertClose(_ got: Double, _ want: Double, _ label: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let e = relErr(got, want)
        XCTAssertLessThanOrEqual(e, 1e-9, "\(label): got \(got) want \(want) (relErr \(e))", file: file, line: line)
    }

    // MARK: - 1. 词序

    func testLexiconOrderMatchesPipeline() async throws {
        let fx = try fixture("lexicon_order", as: OrderFixture.self)
        let lex = try await Lexicon.load()
        XCTAssertEqual(lex.books.map(\.id), fx.books.map(\.id))
        for b in fx.books {
            let rows = lex.words(b.id)
            XCTAssertEqual(rows.count, b.count, "\(b.id) 词数")
            XCTAssertEqual(lex.book(b.id)?.unitCount, b.units, "\(b.id) 单元数")
            XCTAssertEqual(lex.book(b.id)?.senseGroups, b.groups, "\(b.id) 无歧义分组数")
            XCTAssertEqual(rows.map(\.term), b.terms, "\(b.id) 词序必须与管线产物逐条一致")
            XCTAssertEqual(rows.map(\.unitIndex), b.unitsOf, "\(b.id) 单元分桶")
            XCTAssertEqual(rows.map(\.sense), b.senses, "\(b.id) 选义")
        }
    }

    // MARK: - 2. 释义冲突

    func testSenseConflictMatchesJSAndPython() throws {
        let fx = try fixture("sense_conflict", as: SenseFixture.self)
        XCTAssertEqual(fx.pairs.count, fx.count)
        var jsPyMismatch = 0
        var swiftMismatch: [String] = []
        for p in fx.pairs {
            if p.js != p.py { jsPyMismatch += 1 }
            let got = SenseConflict.conflict(p.a, p.b)
            if got != p.js {
                if swiftMismatch.count < 20 { swiftMismatch.append("\"\(p.a)\" vs \"\(p.b)\" → Swift=\(got) JS=\(p.js)") }
            }
        }
        XCTAssertEqual(jsPyMismatch, 0, "夹具自身 JS/Python 就不一致，先修管线")
        XCTAssertTrue(swiftMismatch.isEmpty,
                      "Swift 与 JS/Python 判定不一致 \(swiftMismatch.count) 处（样本）：\n" + swiftMismatch.joined(separator: "\n"))
    }

    func testContentCharactersFallback() {
        // 全功能字退化：用原串字符集，不能返回空集导致除零
        XCTAssertEqual(SenseConflict.contentCharacters("的"), Set("的"))
        XCTAssertEqual(SenseConflict.contentCharacters("银行"), Set("银行"))
        XCTAssertFalse(SenseConflict.conflict("的", "是"))
        XCTAssertTrue(SenseConflict.conflict("", "状态"))
        XCTAssertTrue(SenseConflict.conflict("状态", "状态栏"))
    }

    // MARK: - 3. FSRS

    func testFSRSTrajectoriesMatchPrototype() throws {
        let fx = try fixture("fsrs_trajectories", as: FSRSFixture.self)
        XCTAssertEqual(fx.cases.count, fx.count)
        var worst = 0.0
        var worstLabel = ""
        var steps = 0
        for c in fx.cases {
            var card = c.start.swift
            for (i, s) in c.steps.enumerated() {
                let label = "\(c.id)#\(i)"
                XCTAssertEqual(card.reps, s.before.reps, "\(label) 起点 reps 漂移")
                assertClose(card.stability, s.before.s, "\(label) 起点 stability")

                let r = FSRS.retrievability(card, now: s.now)
                let re = relErr(r, s.retrievability)
                if re > worst { worst = re; worstLabel = "\(label) retrievability" }
                XCTAssertLessThanOrEqual(re, 1e-9, "\(label) retrievability: \(r) vs \(s.retrievability)")

                let rating = try XCTUnwrap(Rating(rawValue: s.rating))
                card = FSRS.schedule(card, rating: rating, now: s.now)
                steps += 1

                XCTAssertEqual(card.state, s.out.st, "\(label) state")
                XCTAssertEqual(card.reps, s.out.reps, "\(label) reps")
                XCTAssertEqual(card.lapses, s.out.lapses, "\(label) lapses")
                for (got, want, name) in [(card.stability, s.out.s, "stability"),
                                          (card.difficulty, s.out.d, "difficulty"),
                                          (card.due, s.out.due, "due"),
                                          (card.last, s.out.last, "last"),
                                          (card.seen, s.out.seen, "seen")] {
                    let e = relErr(got, want)
                    if e > worst { worst = e; worstLabel = "\(label) \(name)" }
                    XCTAssertLessThanOrEqual(e, 1e-9, "\(label) \(name): \(got) vs \(want)")
                }
            }
        }
        XCTAssertEqual(steps, 3485, "步数应与夹具 manifest 一致")
        // 逐条容差之外再压一道总闸门：算法真飘了这里会先炸
        XCTAssertLessThan(worst, 1e-12, "最大相对误差 \(worst) 出现在 \(worstLabel)")
        print("FSRS  parity: \(fx.cases.count) 条轨迹 / \(steps) 步，最大相对误差 \(worst)")
    }

    func testFSRSConstants() {
        XCTAssertEqual(FSRS.decay, -0.5)
        XCTAssertEqual(FSRS.factor, 19.0 / 81.0, accuracy: 1e-15)
        XCTAssertEqual(FSRS.targetRetention, 0.9)
        XCTAssertEqual(FSRS.firstIntervals, [2 * kMinute, 6 * kMinute, kDay, 3 * kDay])
        XCTAssertEqual(FSRS.stabilitySeeds, [0.4, 0.9, 2.6, 5.2])
    }

    func testRatingDerivation() {
        XCTAssertEqual(Rating.derive(wrongCount: 0, elapsed: 1200), .easy)
        XCTAssertEqual(Rating.derive(wrongCount: 0, elapsed: 2999), .easy)
        XCTAssertEqual(Rating.derive(wrongCount: 0, elapsed: 3000), .good)
        XCTAssertEqual(Rating.derive(wrongCount: 0, elapsed: 9000), .good)
        XCTAssertEqual(Rating.derive(wrongCount: 1, elapsed: 500), .hard)
        XCTAssertEqual(Rating.derive(wrongCount: 2, elapsed: 500), .again)
        XCTAssertEqual(Rating.derive(wrongCount: 5, elapsed: 9000), .again)
    }

    // MARK: - 4. 学习计划

    func testSessionPlansMatchPrototype() async throws {
        let fx = try fixture("session_plans", as: PlanFixture.self)
        let lex = try await Lexicon.load()
        XCTAssertEqual(fx.cases.count, fx.count)

        for c in fx.cases {
            let words = lex.words(c.book)
            var cards: [String: ReviewCard] = [:]
            for (k, v) in c.cards {
                cards[k] = ReviewCard(state: v.st, due: v.due, reps: v.reps)
            }
            let ctx = QueueContext(cards: cards, dailyNew: c.dailyNew, dailyReview: c.dailyReview,
                                   todayNew: c.todayNew, todayReview: c.todayReview, now: c.now)
            let plan = SessionPlanner.plan(words: words, book: c.book, ctx: ctx, unit: c.unit, free: c.free)
            let label = "\(c.id)[\(c.book)/\(c.name)]"

            XCTAssertEqual(plan.cap, c.expect.cap, "\(label) cap")
            XCTAssertEqual(plan.free, c.expect.free, "\(label) free")
            XCTAssertEqual(plan.rounds, c.expect.rounds, "\(label) rounds")
            XCTAssertEqual(SessionPlanner.learnedCount(words, book: c.book, ctx: ctx), c.expect.learned, "\(label) learned")
            XCTAssertEqual(SessionPlanner.masteredCount(words, book: c.book, ctx: ctx), c.expect.mastered, "\(label) mastered")
            XCTAssertEqual(plan.pool.count, c.expect.pool.count, "\(label) pool 长度")
            for (i, e) in c.expect.pool.enumerated() where i < plan.pool.count {
                XCTAssertEqual(plan.pool[i].word.term, e.term, "\(label) pool[\(i)] 词")
                XCTAssertEqual(plan.pool[i].kind.rawValue, e.kind, "\(label) pool[\(i)] 类型")
            }
        }
    }

    /// 原型阶段踩过的坑：首页写「2 局」，实际发 3 局。
    /// 这里对每个场景断言「承诺 = 实发」，并且每局都无同屏歧义。
    func testPromiseEqualsDeliveredRounds() async throws {
        let fx = try fixture("session_plans", as: PlanFixture.self)
        let lex = try await Lexicon.load()
        for c in fx.cases {
            let words = lex.words(c.book)
            var cards: [String: ReviewCard] = [:]
            for (k, v) in c.cards { cards[k] = ReviewCard(state: v.st, due: v.due, reps: v.reps) }
            let ctx = QueueContext(cards: cards, dailyNew: c.dailyNew, dailyReview: c.dailyReview,
                                   todayNew: c.todayNew, todayReview: c.todayReview, now: c.now)
            var rng = SeededRandom(seed: 7)
            let built = SessionPlanner.build(words: words, book: c.book, ctx: ctx,
                                             unit: c.unit, free: c.free, rng: &rng)
            let label = "\(c.id)[\(c.book)/\(c.name)]"
            XCTAssertEqual(built.rounds.count, c.expect.rounds, "\(label) 承诺 \(c.expect.rounds) 局，实发 \(built.rounds.count) 局")
            XCTAssertEqual(built.free, c.expect.free, "\(label) free")
            for (ri, round) in built.rounds.enumerated() {
                XCTAssertEqual(round.count, SessionPlanner.pairsPerRound, "\(label) 第 \(ri) 局不是 5 对")
                XCTAssertFalse(SenseConflict.anyConflict(in: round), "\(label) 第 \(ri) 局存在同屏歧义")
                XCTAssertEqual(Set(round.map(\.term)).count, round.count, "\(label) 第 \(ri) 局有重复词")
                for w in round { XCTAssertNotNil(built.kinds[w.term], "\(label) \(w.term) 缺 kind") }
            }
        }
    }

    // MARK: - 5. 真实词库压测

    /// 开局歧义探针的 Swift 版，与 `node tools/qa/probe_rounds.mjs` 同一套场景。
    ///
    /// 内容体检只压 `makeRound(25 词窗口)`，那条路径几乎必成功；真正开局走 `build`，
    /// 剩余词凑不出 5 个两两不冲突时旧实现会兜底硬塞 —— 1,440 次开局里 100 次中招。
    /// 这里在真实词库 + 各种学习进度下跑完整开局，逐局检查歧义与局数承诺。
    func testDeliveredRoundsAcrossLearningStates() async throws {
        let lex = try await Lexicon.load()
        let MIN = kMinute, DAY = kDay
        // 与探针一致的固定时刻：2026-11-17T09:30:00Z（JS Date.UTC(2026,10,17,9,30,0)）
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let now = Millis(utc.date(from: DateComponents(year: 2026, month: 11, day: 17,
                                                       hour: 9, minute: 30, second: 0))!
            .timeIntervalSince1970 * 1000)
        var rng = SeededRandom(seed: 20_261_117)

        struct Scenario {
            let name: String; let learned: Int; let n: Int; let rv: Int
            let unit: Int?; let free: Bool; let dailyNew: Int; let dailyReview: Int
        }
        let scenarios: [Scenario] = [
            .init(name: "fresh", learned: 0, n: 0, rv: 0, unit: nil, free: false, dailyNew: 10, dailyReview: 40),
            .init(name: "partial", learned: 60, n: 4, rv: 10, unit: nil, free: false, dailyNew: 10, dailyReview: 40),
            .init(name: "daily-done", learned: 200, n: 10, rv: 40, unit: nil, free: false, dailyNew: 10, dailyReview: 40),
            .init(name: "overdue", learned: 400, n: 0, rv: 0, unit: nil, free: false, dailyNew: 10, dailyReview: 40),
            .init(name: "free", learned: 120, n: 10, rv: 40, unit: nil, free: true, dailyNew: 10, dailyReview: 40),
            .init(name: "unit-first", learned: 0, n: 0, rv: 0, unit: 0, free: false, dailyNew: 10, dailyReview: 40),
            .init(name: "unit-mid", learned: 250, n: 3, rv: 12, unit: 7, free: false, dailyNew: 10, dailyReview: 40),
            .init(name: "unit-last", learned: Int.max, n: 10, rv: 40, unit: -1, free: false, dailyNew: 10, dailyReview: 40),
            .init(name: "tiny-quota", learned: 80, n: 0, rv: 0, unit: nil, free: false, dailyNew: 5, dailyReview: 10),
        ]
        let dueOffsets: [Millis] = [-30 * DAY, -7 * DAY, -DAY, -MIN, 0, MIN, DAY, 7 * DAY, 30 * DAY]
        let stabilities: [Double] = [0.25, 0.4, 0.9, 2.6, 5.2, 8, 15, 30, 90]
        let repeats = 40

        var sessions = 0, badRounds = 0, badPairs = 0, promiseBreak = 0, sizeBreak = 0
        var samples: [String] = []

        for book in lex.books {
            let words = lex.words(book.id)
            for sc in scenarios {
                for _ in 0..<repeats {
                    let learned = min(sc.learned, words.count)
                    let idxs = rng.shuffle(Array(0..<words.count))
                    var cards: [String: ReviewCard] = [:]
                    for i in idxs.prefix(learned) {
                        let w = words[i]
                        cards[w.key] = ReviewCard(
                            state: Int(rng.unit() * 4),
                            stability: stabilities[Int(rng.unit() * Double(stabilities.count))],
                            difficulty: Double(1 + Int(rng.unit() * 10)),
                            due: now + dueOffsets[Int(rng.unit() * Double(dueOffsets.count))],
                            reps: 1 + Int(rng.unit() * 8), lapses: Int(rng.unit() * 4),
                            last: now - Millis(Int(rng.unit() * 20)) * DAY, seen: now - 40 * DAY)
                    }
                    let ctx = QueueContext(cards: cards, dailyNew: sc.dailyNew, dailyReview: sc.dailyReview,
                                           todayNew: sc.n, todayReview: sc.rv, now: now)
                    let unit = sc.unit == -1 ? book.unitCount - 1 : sc.unit
                    let plan = SessionPlanner.plan(words: words, book: book.id, ctx: ctx, unit: unit, free: sc.free)
                    let built = SessionPlanner.build(words: words, book: book.id, ctx: ctx,
                                                     unit: unit, free: sc.free, rng: &rng)
                    sessions += 1
                    let label = "\(book.id)/\(sc.name)"
                    if built.rounds.count != plan.rounds { promiseBreak += 1 }
                    for (ri, round) in built.rounds.enumerated() {
                        if round.count != SessionPlanner.pairsPerRound { sizeBreak += 1 }
                        var bad = 0
                        for a in 0..<round.count {
                            for b in (a + 1)..<round.count where SenseConflict.conflict(round[a].sense, round[b].sense) { bad += 1 }
                        }
                        if bad > 0 {
                            badRounds += 1; badPairs += bad
                            if samples.count < 8 {
                                samples.append("\(label) 第 \(ri + 1) 局：" + round.map { "\($0.term)=\($0.sense)" }.joined(separator: " / "))
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(sessions, 4 * scenarios.count * repeats)
        XCTAssertEqual(badRounds, 0, "歧义局样本：\n" + samples.joined(separator: "\n"))
        XCTAssertEqual(badPairs, 0)
        XCTAssertEqual(promiseBreak, 0, "首页承诺局数必须等于实发局数")
        XCTAssertEqual(sizeBreak, 0, "每局必须是 5 对")
        print("开局探针 \(sessions) 次：歧义局 \(badRounds) · 歧义对 \(badPairs) · 承诺不符 \(promiseBreak)")
    }

    /// 与管线同一道生死线：20,000 局，0 歧义对，0 出题失败。
    func testRealLexiconTwentyThousandRounds() async throws {
        let lex = try await Lexicon.load()
        let result = ContentAudit.run(wordsByBook: lex.wordsByBook, rounds: 20_000, seed: 20_261_117)
        XCTAssertEqual(result.rounds, 20_000)
        XCTAssertEqual(result.ambiguous, 0, "同屏歧义对必须为 0")
        XCTAssertEqual(result.failed, 0, "出题失败必须为 0")
        XCTAssertEqual(result.per.count, 4)
        print("内容体检 20,000 局：歧义 \(result.ambiguous) · 失败 \(result.failed) · \(Int(result.ms)) ms")
    }

    // MARK: - 6. 随机数

    func testSeededRandomIsDeterministic() {
        var a = SeededRandom(seed: 42)
        var b = SeededRandom(seed: 42)
        let xs = (0..<1000).map { _ in a.next() }
        let ys = (0..<1000).map { _ in b.next() }
        XCTAssertEqual(xs, ys)
        var c = SeededRandom(seed: 43)
        XCTAssertNotEqual(xs, (0..<1000).map { _ in c.next() })

        var r = SeededRandom(seed: 1)
        for _ in 0..<10_000 {
            let u = r.unit()
            XCTAssertGreaterThanOrEqual(u, 0)
            XCTAssertLessThan(u, 1)
        }
        let arr = Array(0..<50)
        var s1 = SeededRandom(seed: 99)
        var s2 = SeededRandom(seed: 99)
        XCTAssertEqual(s1.shuffle(arr), s2.shuffle(arr))
        XCTAssertEqual(s1.shuffle(arr).sorted(), arr, "洗牌不能丢元素")
    }
}