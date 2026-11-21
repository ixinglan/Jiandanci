import XCTest
@testable import Jiandanci

/// 冒烟测试：确认工程能编译、测试宿主能注入、词库能进 Bundle。
/// 跨语言一致性夹具在 `EngineParityTests` 里。
final class SmokeTests: XCTestCase {

    func testLexiconLoadsFromBundle() async throws {
        let lexicon = try await Lexicon.load()
        XCTAssertEqual(lexicon.books.count, 4, "只应有四级/六级/托福/雅思四本")
        XCTAssertEqual(lexicon.books.map(\.id), ["cet4", "cet6", "toefl", "ielts"])
        XCTAssertEqual(lexicon.totalWords, 10513)
        var counts: [String: Int] = [:]
        for b in lexicon.books { counts[b.id] = lexicon.words(b.id).count }
        XCTAssertEqual(counts, ["cet4": 3804, "cet6": 1942, "toefl": 3389, "ielts": 1378])
    }

    func testWordKeyIsBookScoped() async throws {
        let lexicon = try await Lexicon.load()
        let word = try XCTUnwrap(lexicon.word(book: "cet4", term: "state"))
        XCTAssertEqual(word.key, "cet4:state")
        XCTAssertEqual(word.sense, "状态")
        XCTAssertEqual(word.phoneticDisplay, "/steit/")
    }

    func testProgressStoreRoundTrip() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jd-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try ProgressStore(directory: dir)
        try await store.migrate()

        var w = ProgressStore.Write()
        w.cards["cet4:state"] = ReviewCard(state: 1, stability: 2.6, difficulty: 5,
                                           due: 1_000_000, reps: 1, lapses: 0,
                                           last: 900_000, seen: 900_000)
        w.logs = [ReviewLog(key: "cet4:state", rating: 3, elapsed: 1800, at: 900_000)]
        w.daily["2026-11-17"] = DailyStat(newCount: 5, reviewCount: 3, rounds: 2, ok: 8, all: 10, ms: 42_000)
        w.streak = Streak(count: 3, best: 7, lastDay: "2026-11-17")
        w.starAdd = ["cet4:abandon"]
        w.settings = AppSettings()
        w.activeBook = "toefl"
        try await store.commit(w)

        // 重新开一个连接读，模拟杀进程重启
        let reopened = try ProgressStore(directory: dir)
        try await reopened.migrate()
        let s = try await reopened.snapshot()
        XCTAssertEqual(s.cards["cet4:state"]?.stability, 2.6)
        XCTAssertEqual(s.cards["cet4:state"]?.reps, 1)
        XCTAssertEqual(s.daily["2026-11-17"]?.ok, 8)
        XCTAssertEqual(s.streak, Streak(count: 3, best: 7, lastDay: "2026-11-17"))
        XCTAssertEqual(s.starred, ["cet4:abandon"])
        XCTAssertEqual(s.activeBook, "toefl")
        let logCountAfterCommit = try await reopened.logCount()
        XCTAssertEqual(logCountAfterCommit, 1)

        try await reopened.reset()
        let empty = try await reopened.snapshot()
        XCTAssertTrue(empty.cards.isEmpty)
        let logCountAfterReset = try await reopened.logCount()
        XCTAssertEqual(logCountAfterReset, 0)
    }

    func testLogCapIsEnforced() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jd-cap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try ProgressStore(directory: dir)
        try await store.migrate()
        var w = ProgressStore.Write()
        w.logs = (0..<(ProgressStore.logCap + 50)).map {
            ReviewLog(key: "cet4:w\($0)", rating: 3, elapsed: 1000, at: Double($0))
        }
        try await store.commit(w)
        let capped = try await store.logCount()
        XCTAssertEqual(capped, ProgressStore.logCap)
        let recent = try await store.logs(limit: 1)
        XCTAssertEqual(recent.first?.key, "cet4:w\(ProgressStore.logCap + 49)", "保留的必须是最新的")
    }
}