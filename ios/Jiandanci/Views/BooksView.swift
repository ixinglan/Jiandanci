import SwiftUI

/// 词书：四本卡片，点进去是单元网格。全部单元都能点——
/// 四级 191 单元、托福 170 单元，截断会让后面的词永远学不到。
struct BooksView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("词书").font(Typo.largeTitle).foregroundStyle(Palette.txt)
                    Text("四本，面向大学与职场。换书不清进度。")
                        .font(Typo.footnote).foregroundStyle(Palette.txt3)

                    ForEach(model.lexicon.books) { b in
                        NavigationLink(value: b.id) {
                            bookCard(b)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: 660, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Palette.ink900.ignoresSafeArea())
            .navigationDestination(for: String.self) { id in
                BookDetailView(bookID: id)
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { openPendingBook(model.detailBook) }
            .onChange(of: model.detailBook) { _, id in openPendingBook(id) }
        }
    }

    /// 今日页点「当前词书」时只设置 detailBook，这里负责把它变成真正的导航。
    private func openPendingBook(_ id: String?) {
        guard let id, model.lexicon.book(id) != nil else { return }
        path = [id]
        model.detailBook = nil
    }

    private func bookCard(_ b: Book) -> some View {
        let ctx = model.queueContext()
        let words = model.lexicon.words(b.id)
        let learned = SessionPlanner.learnedCount(words, book: b.id, ctx: ctx)
        let mastered = SessionPlanner.masteredCount(words, book: b.id, ctx: ctx)
        let due = SessionPlanner.dueWords(words, book: b.id, ctx: ctx).count
        let accent = Palette.bookAccent(b.accentHex)
        let active = b.id == model.progress.activeBook

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 11) {
                Text(String(b.title.prefix(1)))
                    .font(Typo.title).foregroundStyle(Palette.inkOnAccent)
                    .frame(width: 42, height: 42)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(accent))
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.title).font(Typo.headline).foregroundStyle(Palette.txt)
                    Text(b.subtitle).font(Typo.caption).foregroundStyle(Palette.txt3)
                }
                Spacer()
                if active { Chip("进行中", color: accent, filled: true) }
            }
            Text(b.blurb)
                .font(Typo.footnote).foregroundStyle(Palette.txt2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 9) {
                Text("\(b.wordCount) 词").font(Typo.caption).foregroundStyle(Palette.txt3)
                ProgressBar(b.wordCount > 0 ? Double(learned) / Double(b.wordCount) : 0,
                            color: accent, height: 6)
                Text("\(learned)/\(b.wordCount)")
                    .font(Typo.caption.monospacedDigit()).foregroundStyle(Palette.txt3)
            }
            HStack(spacing: 7) {
                Chip("掌握 \(mastered)", color: Palette.ok)
                Chip("\(b.unitCount) 单元", color: Palette.txt2)
                Chip("待复习 \(due)", color: Palette.amber)
            }
        }
        .padding(15)
        .glassPanel(tint: Palette.ink700)
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
                .strokeBorder(active ? accent.opacity(0.6) : .clear, lineWidth: 1.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(b.title)，\(b.wordCount) 词，已学 \(learned)，掌握 \(mastered)")
    }
}

struct BookDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bookID: String

    var body: some View {
        if let b = model.lexicon.book(bookID) {
            let accent = Palette.bookAccent(b.accentHex)
            let ctx = model.queueContext()
            let words = model.lexicon.words(bookID)
            let learned = SessionPlanner.learnedCount(words, book: bookID, ctx: ctx)
            let mastered = SessionPlanner.masteredCount(words, book: bookID, ctx: ctx)
            let buckets = bucketed(words, units: b.unitCount)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(b, accent: accent, learned: learned, mastered: mastered)

                    PrimaryButton("开始本书学习", subtitle: "按今日额度自动排局", color: accent) {
                        Task { await model.startSession(book: bookID) }
                    }

                    HStack {
                        Eyebrow("单元")
                        Spacer()
                        Text("共 \(b.unitCount) 个单元，点单元直接练习")
                            .font(Typo.caption2).foregroundStyle(Palette.txt3)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 5),
                              spacing: 9) {
                        ForEach(0..<b.unitCount, id: \.self) { u in
                            unitCell(u, words: buckets[u], accent: accent, now: ctx.now)
                        }
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 8)
                .padding(.bottom, 34)
                .frame(maxWidth: 660, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Palette.ink900.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Label("词书", systemImage: "chevron.left")
                            .font(Typo.footnote.weight(.semibold))
                            .foregroundStyle(Palette.txt2)
                    }
                    .pressable()
                    Spacer()
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, 8)
                .background(Palette.ink900.opacity(0.96))
            }
        } else {
            EmptyState(icon: "books.vertical", title: "词书不存在", detail: "返回词书列表重新选择。")
                .background(Palette.ink900.ignoresSafeArea())
        }
    }

    /// 先分桶再统计，避免每个单元都 filter 一遍全书（O(词数 × 单元数)）。
    private func bucketed(_ words: [Word], units: Int) -> [[Word]] {
        var out = Array(repeating: [Word](), count: max(1, units))
        for w in words where w.unitIndex >= 0 && w.unitIndex < out.count {
            out[w.unitIndex].append(w)
        }
        return out
    }

    private func header(_ b: Book, accent: Color, learned: Int, mastered: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Text(String(b.title.prefix(1)))
                    .font(Typo.title).foregroundStyle(Palette.inkOnAccent)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent))
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.title).font(Typo.title).foregroundStyle(Palette.txt)
                    Text(b.subtitle).font(Typo.caption).foregroundStyle(Palette.txt3)
                }
                Spacer()
                if b.id != model.progress.activeBook {
                    Button {
                        Task {
                            await model.switchBook(b.id)
                            model.toast("已切换到《\(b.title)》", .ok)
                        }
                    } label: {
                        Chip("设为当前", color: Palette.amber)
                    }
                    .pressable()
                } else {
                    Chip("进行中", color: accent, filled: true)
                }
            }
            Text(b.blurb).font(Typo.footnote).foregroundStyle(Palette.txt2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                StatTile("\(b.wordCount)", "总词数", color: accent,
                         icon: "books.vertical.fill", unit: "词")
                StatTile("\(learned)", "已学", color: Palette.teal,
                         icon: "bookmark.fill", unit: "词")
                StatTile("\(mastered)", "掌握", color: Palette.ok,
                         icon: "checkmark.seal.fill", unit: "词")
            }
        }
        .padding(15)
        .glassPanel(tint: Palette.ink700)
    }

    private func unitCell(_ u: Int, words: [Word], accent: Color, now: Millis) -> some View {
        var ln = 0, ms = 0
        var due = false
        for w in words {
            if let c = model.progress.cards[w.key] {
                ln += 1
                if c.state >= 3 { ms += 1 }
                if c.due <= now { due = true }
            }
        }
        let allMastered = !words.isEmpty && ms == words.count
        let tint: Color = allMastered ? Palette.ok.opacity(0.16)
            : (ln > 0 ? accent.opacity(0.16) : Palette.ink600.opacity(0.9))
        let border: Color = allMastered ? Palette.ok.opacity(0.5)
            : (ln > 0 ? accent.opacity(0.4) : Palette.line)

        return Button {
            Task { await model.startSession(book: bookID, unit: u) }
        } label: {
            VStack(spacing: 2) {
                Text("\(u + 1)")
                    .font(Typo.headline.monospacedDigit())
                    .foregroundStyle(allMastered ? Palette.ok : Palette.txt)
                Text("\(ln)/\(words.count)")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(Palette.txt3)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(border, lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if due {
                    Circle().fill(Palette.amber).frame(width: 6, height: 6)
                        .padding(5)
                }
            }
        }
        .pressable()
        .accessibilityLabel("第 \(u + 1) 单元，已学 \(ln) / \(words.count)" + (due ? "，有到期复习" : ""))
    }
}