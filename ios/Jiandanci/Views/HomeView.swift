import SwiftUI

/// 今日：问候 + 完成度环 + 新词/复习队列 + 主 CTA + 当前词书。
/// CTA 的局数直接问 `SessionPlanner.plan`，绝不自己再算一遍。
struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let book = model.activeBook
        let words = model.lexicon.words(model.progress.activeBook)
        let ctx = model.queueContext()
        let due = SessionPlanner.dueWords(words, book: model.progress.activeBook, ctx: ctx)
        let fresh = SessionPlanner.newWords(words, book: model.progress.activeBook, ctx: ctx)
        let rn = min(ctx.remainingNew, fresh.count)
        let rv = min(ctx.remainingReview, due.count)
        let total = rn + rv
        let plan = model.plannedSession(free: total <= 0)
        let learned = SessionPlanner.learnedCount(words, book: model.progress.activeBook, ctx: ctx)
        let mastered = SessionPlanner.masteredCount(words, book: model.progress.activeBook, ctx: ctx)
        let t = model.todayStat()
        let goal = model.progress.settings.dailyNew + rv
        let done = t.newCount + t.reviewCount
        let pct = goal > 0 ? clamp(Double(done) / Double(goal), 0, 1) : 1
        let accent = book.map { Palette.bookAccent($0.accentHex) } ?? Palette.accent

        ScreenScaffold(greeting(), subtitle: "简单词 · 配对记忆，每天一点点") {
            hero(plan: plan, total: total, pct: pct, accent: accent,
                 bookTitle: book?.title ?? "—", mastered: mastered)

            queueSection(rn: rn, rv: rv, fresh: fresh.count, due: due.count,
                         learned: learned, bookTitle: book?.title ?? "", accent: accent)

            if model.progress.cards.isEmpty {
                howToPlay
            }

            PrimaryButton(
                total > 0 ? "开始学习" : (learned > 0 ? "自由复习" : "开始学习"),
                subtitle: ctaSubtitle(plan: plan, total: total),
                color: accent
            ) {
                Task { await model.startSession(free: total <= 0) }
            }
            .padding(.top, 2)

            HStack(spacing: 10) {
                StatTile("\(done)", "今日已学")
                StatTile(t.all > 0 ? "\(Int((Double(t.ok) / Double(t.all) * 100).rounded()))%" : "—",
                         "正确率", color: Palette.teal)
                StatTile("\(totalLearned)", "累计学过", color: Palette.violet)
            }

            if let book {
                bookCard(book, learned: learned, accent: accent)
            }

            if model.progress.streak.count > 0 {
                streakNote
            }
        }
    }

    private var totalLearned: Int {
        model.progress.cards.count
    }

    private func ctaSubtitle(plan: SessionPlan, total: Int) -> String {
        if total > 0 {
            let mins = max(1, Int((Double(plan.rounds) * 0.7).rounded()))
            return "\(plan.rounds) 局配对 · \(plan.cap) 词 · 约 \(mins) 分钟"
        }
        return "自由复习 \(plan.rounds) 局 · 不占今日额度"
    }

    private func hero(plan: SessionPlan, total: Int, pct: Double, accent: Color,
                      bookTitle: String, mastered: Int) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                headline(total: total)
                HStack(spacing: 6) {
                    Chip(bookTitle, color: accent, filled: true)
                    Text("已掌握 \(mastered)")
                        .font(Typo.caption).foregroundStyle(Palette.txt3)
                }
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill")
                        .font(.caption).foregroundStyle(Palette.orange)
                    Text("连续 \(model.progress.streak.count) 天")
                        .font(Typo.caption.weight(.semibold)).foregroundStyle(Palette.txt2)
                }
            }
            Spacer(minLength: 4)
            ProgressRing(pct, color: accent)
                .frame(width: 88, height: 88)
        }
        .padding(18)
        .glassPanel(tint: Palette.ink700)
    }

    @ViewBuilder
    private func headline(total: Int) -> some View {
        let ctx = model.queueContext()
        let words = model.lexicon.words(model.progress.activeBook)
        let rn = min(ctx.remainingNew, SessionPlanner.newWords(words, book: model.progress.activeBook, ctx: ctx).count)
        let rv = min(ctx.remainingReview, SessionPlanner.dueWords(words, book: model.progress.activeBook, ctx: ctx).count)
        if rn > 0 {
            (Text("今天背 ").font(Typo.title).foregroundStyle(Palette.txt)
             + Text("\(rn)").font(Typo.title).foregroundStyle(Palette.accent)
             + Text(" 个新词").font(Typo.title).foregroundStyle(Palette.txt))
        } else if rv > 0 {
            (Text("今天复习 ").font(Typo.title).foregroundStyle(Palette.txt)
             + Text("\(rv)").font(Typo.title).foregroundStyle(Palette.teal)
             + Text(" 个词").font(Typo.title).foregroundStyle(Palette.txt))
        } else {
            Text("今天的任务完成了").font(Typo.title).foregroundStyle(Palette.ok)
        }
    }

    private func queueSection(rn: Int, rv: Int, fresh: Int, due: Int,
                              learned: Int, bookTitle: String, accent: Color) -> some View {
        VStack(spacing: 10) {
            queueRow(icon: "sparkles", color: accent, n: rn, title: "新词",
                     detail: fresh > 0
                        ? "从\(bookTitle)第 \(learned / 20 + 1) 单元开始 · 全书还剩 \(fresh) 个新词"
                        : "这本词书的新词都学过了")
            queueRow(icon: "arrow.triangle.2.circlepath", color: Palette.teal, n: rv, title: "复习",
                     detail: due > 0
                        ? (rv < due
                            ? "共 \(due) 词到期，今日上限 \(model.progress.settings.dailyReview)，其余顺延"
                            : "\(due) 个词到了最佳复习时机")
                        : "今天还没有到期的词")
        }
    }

    private func queueRow(icon: String, color: Color, n: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(Circle().fill(color.opacity(0.15)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(Typo.headline).foregroundStyle(Palette.txt)
                    Text("\(n)").font(Typo.headline.monospacedDigit()).foregroundStyle(color)
                }
                Text(detail).font(Typo.caption).foregroundStyle(Palette.txt3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .glassPanel(radius: Metrics.cardRadius, tint: Palette.ink700)
        .accessibilityElement(children: .combine)
    }

    private func bookCard(_ book: Book, learned: Int, accent: Color) -> some View {
        Button {
            model.selectedTab = .books
            model.detailBook = book.id
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(String(book.title.prefix(1)))
                        .font(Typo.headline).foregroundStyle(Palette.inkOnAccent)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(accent))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(book.title) · \(book.subtitle)")
                            .font(Typo.headline).foregroundStyle(Palette.txt)
                        Text("\(book.wordCount) 词 · \(book.unitCount) 单元 · 已学 \(learned)")
                            .font(Typo.caption).foregroundStyle(Palette.txt3)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold)).foregroundStyle(Palette.txt3)
                }
                ProgressBar(book.wordCount > 0 ? Double(learned) / Double(book.wordCount) : 0,
                            color: accent, height: 6)
            }
            .padding(14)
            .glassPanel(radius: Metrics.cardRadius, tint: Palette.ink700)
        }
        .pressable()
    }

    private var howToPlay: some View {
        VStack(alignment: .leading, spacing: 11) {
            SectionTitle("第一次来？", trailing: "一局约 1 分钟")
            step(1, "先点左边的英文卡", "点整张卡就会朗读，不用找喇叭按钮")
            step(2, "再点右边对应的中文", "两列顺序分别打乱，位置不是线索")
            step(3, "答对即配对，答错也不惩罚", "不扣心心、不限次数，只断连击")
        }
        .padding(15)
        .glassPanel(tint: Palette.ink700)
    }

    private func step(_ index: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Palette.inkOnAccent)
                .frame(width: 21, height: 21)
                .background(Circle().fill(Palette.accent))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Typo.footnote.weight(.semibold))
                    .foregroundStyle(Palette.txt)
                Text(detail)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.txt3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var streakNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "flame.fill").foregroundStyle(Palette.orange)
            Text("已连续学习 \(model.progress.streak.count) 天，最长 \(model.progress.streak.best) 天。别断。")
                .font(Typo.footnote).foregroundStyle(Palette.txt2)
            Spacer()
        }
        .padding(12)
        .glassPanel(radius: Metrics.chipRadius, tint: Palette.ink700)
    }
}