import Foundation

/// 词库快照：加载一次，之后是纯值。
///
/// 为什么不是 actor：词库随 Bundle 走、永不写，加载完就完全不可变。
/// 做成 Sendable 值类型后主线程可以同步读，出题器零 IO 零等待，
/// 也省掉 UI 侧满屏的 await。字典是 COW 的，按值传递不会真拷贝 10,513 条词。
public struct Lexicon: Sendable {

    public struct LoadError: Error, CustomStringConvertible {
        public let message: String
        public var description: String { message }
    }

    public let books: [Book]
    public let wordsByBook: [String: [Word]]
    public let byKey: [String: Word]
    public let buildInfo: [String: String]

    public static let empty = Lexicon(books: [], wordsByBook: [:], byKey: [:], buildInfo: [:])

    public var totalWords: Int { byKey.count }
    public var isEmpty: Bool { books.isEmpty }

    public func book(_ id: String) -> Book? { books.first { $0.id == id } }
    public func words(_ bookID: String) -> [Word] { wordsByBook[bookID] ?? [] }
    public func word(_ key: String) -> Word? { byKey[key] }
    public func word(book: String, term: String) -> Word? { byKey[keyOf(book, term)] }

    /// 某个单元的全部词。unit 从 0 开始。
    public func unitWords(_ bookID: String, unit: Int) -> [Word] {
        words(bookID).filter { $0.unitIndex == unit }
    }

    /// 从 Bundle 里的 `lexicon.sqlite` 加载。找不到就抛，不静默降级——
    /// 词库缺失时整个 App 没有意义，宁可显式失败。
    public static func load(bundle: Bundle = .main) async throws -> Lexicon {
        guard let url = bundle.url(forResource: "lexicon", withExtension: "sqlite") else {
            throw LoadError(message: "Bundle 里没有 lexicon.sqlite，请确认词库已加入 Resources")
        }
        let db = try Database(path: url.path, readOnly: true)

        var loadedBooks: [Book] = []
        for r in try await db.query("""
            SELECT id, title, subtitle, accent, blurb, word_count, unit_count, sense_groups, display_order
            FROM books ORDER BY display_order
            """) {
            loadedBooks.append(Book(
                id: r[0].stringValue, title: r[1].stringValue, subtitle: r[2].stringValue,
                accentHex: r[3].stringValue, blurb: r[4].stringValue,
                wordCount: r[5].intValue, unitCount: r[6].intValue,
                senseGroups: r[7].intValue, displayOrder: r[8].intValue))
        }
        guard !loadedBooks.isEmpty else {
            throw LoadError(message: "词库 books 表为空，产物可能损坏")
        }

        var grouped: [String: [Word]] = [:]
        var indexed: [String: Word] = [:]
        grouped.reserveCapacity(loadedBooks.count)
        let rows = try await db.query("""
            SELECT id, book_id, term, phonetic, sense, alt_senses, pos, freq_rank, sense_group, unit_index
            FROM words ORDER BY book_id, id
            """)
        indexed.reserveCapacity(rows.count)
        for r in rows {
            let w = Word(
                rowID: r[0].int64Value, bookID: r[1].stringValue, term: r[2].stringValue,
                phonetic: r[3].stringValue, sense: r[4].stringValue,
                altSenses: decodeAlt(r[5].optionalString), pos: r[6].stringValue,
                freqRank: r[7].intValue, senseGroup: r[8].intValue, unitIndex: r[9].intValue)
            grouped[w.bookID, default: []].append(w)
            indexed[w.key] = w
        }
        // ⚠️ 词序以 rowid 为准，不要按 freq_rank 重排。
        // 管线的排序键是 (frq, bnc, -collins, -oxford, word) 五元组，
        // 而 freq_rank 列只是 `frq or bnc` 的展示值——frq=0 的词（如 centre）
        // 会拿到很小的 bnc 值，按它重排会把 451 个词甩到错误的位置。
        // 管线是按规范序逐行 INSERT 的，所以 rowid 就是规范序。
        var meta: [String: String] = [:]
        for r in try await db.query("SELECT key, value FROM build_meta") {
            meta[r[0].stringValue] = r[1].stringValue
        }
        return Lexicon(books: loadedBooks, wordsByBook: grouped, byKey: indexed, buildInfo: meta)
    }

    private static func decodeAlt(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
}