import SwiftUI

/// 今日页。叙事顺序：问候/连胜 → 一张主任务卡（完成度环 + 新词/复习两个队列，
/// 所有「今天的数字」集中在这一张卡里，不再分散重复）→ 底部固定 CTA（拇指位）
/// → 今日数据（每个数字都带完整含义标签）→ 当前词书。
/// CTA 的局数直接问 `SessionPlanner.plan`，绝不自己再算一遍。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showCalendar = false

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
        let t = model.todayStat()
        // 目标必须是一天内固定的值：每日新词额度 + 复习额度与今日到期总数的较小值。
        // 不能用「剩余复习量 rv」——它随复习推进越做越小，而 done 是只增不减的累计值，
        // 两者口径不一致会让「目标/已完成」文案自相矛盾、圆环百分比失真。
        let goal = model.progress.settings.dailyNew
            + min(model.progress.settings.dailyReview, due.count)
        let done = t.newCount + t.reviewCount
        let pct = goal > 0 ? clamp(Double(done) / Double(goal), 0, 1) : 1
        let accent = book.map { Palette.bookAccent($0.accentHex) } ?? Palette.accent
        let accText = t.all > 0 ? "\(Int((Double(t.ok) / Double(t.all) * 100).rounded()))" : "—"

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                heroCard(rn: rn, rv: rv, total: total, done: done, goal: goal,
                         pct: pct, accent: accent, learned: learned,
                         bookTitle: book?.title ?? "—", freshLeft: fresh.count, dueTotal: due.count)

                if model.progress.cards.isEmpty {
                    howToPlay
                }

                statsSection(done: done, accText: accText)

                if let book {
                    bookSection(book, learned: learned, accent: accent)
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 10)
            .padding(.bottom, 108) // 给底部固定 CTA 让位
            .frame(maxWidth: 660, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Palette.ink900.ignoresSafeArea())
        .sheet(isPresented: $showCalendar) {
            StreakCalendarSheet()
                .environment(model)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(
                total > 0 ? "开始今天的学习" : (learned > 0 ? "自由复习一轮" : "开始学习"),
                subtitle: ctaSubtitle(plan: plan, total: total),
                color: accent
            ) {
                Task { await model.startSession(free: total <= 0) }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .background(
                Palette.ink900.opacity(0.96)
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Palette.line).frame(height: 1)
                    }
            )
        }
    }

    // MARK: - 顶部问候

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(greeting()).font(Typo.largeTitle).foregroundStyle(Palette.txt)
                Text(Self.dateLine)
                    .font(Typo.footnote).foregroundStyle(Palette.txt3)
            }
            Spacer(minLength: 12)
            streakButton
        }
    }

    /// 连胜徽章本身就是日历入口：点一下看整月打卡和断档。
    private var streakButton: some View {
        let count = model.progress.streak.count
        return Button {
            showCalendar = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: count > 0 ? "flame.fill" : "calendar")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(count > 0 ? Palette.orange : Palette.txt3)
                Text(count > 0 ? "\(count) 天" : "打卡")
                    .font(Typo.callout.weight(.bold).monospacedDigit())
                    .foregroundStyle(Palette.txt)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Palette.txt3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(Palette.orange.opacity(count > 0 ? 0.14 : 0.08)))
            .overlay(Capsule().strokeBorder(Palette.orange.opacity(count > 0 ? 0.35 : 0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("连续打卡 \(count) 天，点开查看月度日历")
    }

    static var dateLine: String {
        Date.now.formatted(.dateTime.locale(Locale(identifier: "zh_CN"))
            .month().day().weekday(.short))
    }

    // MARK: - 主任务卡（全页唯一强卡片）

    private func heroCard(rn: Int, rv: Int, total: Int, done: Int, goal: Int,
                          pct: Double, accent: Color, learned: Int,
                          bookTitle: String, freshLeft: Int, dueTotal: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Eyebrow("今日任务", color: accent)
                Spacer()
                Text(bookTitle)
                    .font(Typo.caption.weight(.semibold))
                    .foregroundStyle(Palette.txt3)
                    .lineLimit(1)
            }

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    headline(rn: rn, rv: rv)
                    Text("目标 \(goal) 词，已完成 \(done) 词")
                        .font(Typo.footnote.weight(.medium))
                        .foregroundStyle(Palette.txt2)
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                VStack(spacing: 4) {
                    ProgressRing(pct, color: accent)
                        .frame(width: 86, height: 86)
                    Text("完成度").font(Typo.caption2).foregroundStyle(Palette.txt3)
                }
            }

            HStack(spacing: 10) {
                queueBlock(icon: "sparkles", color: accent, n: rn,
                           title: "新词",
                           // 不写具体单元号：自由复习/单元开练会跳过顺序，
                           // 「已学词数 ÷ 每单元词数」的估算会和真实出题位置对不上。
                           note: rn > 0 ? "第一次学，从最早未学的位置开始" : "今天没有新词")
                queueBlock(icon: "arrow.triangle.2.circlepath", color: Palette.teal, n: rv,
                           title: "复习",
                           note: rv > 0
                               ? (rv < dueTotal ? "还有 \(dueTotal) 词等复习" : "今天可以全部复习完")
                               : "没有需要复习的词")
            }

            if learned > 0 {
                Text("学过的词到期后会自动安排复习。")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.txt3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .heroPanel(accent: accent)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func headline(rn: Int, rv: Int) -> some View {
        if rn > 0 && rv > 0 {
            (Text("学 ").foregroundStyle(Palette.txt)
             + Text("\(rn)").foregroundStyle(Palette.accent)
             + Text(" 个新词，复习 ").foregroundStyle(Palette.txt)
             + Text("\(rv)").foregroundStyle(Palette.teal)
             + Text(" 词").foregroundStyle(Palette.txt))
                .font(Typo.title)
        } else if rn > 0 {
            (Text("今天学 ").foregroundStyle(Palette.txt)
             + Text("\(rn)").foregroundStyle(Palette.accent)
             + Text(" 个新词").foregroundStyle(Palette.txt))
                .font(Typo.title)
        } else if rv > 0 {
            (Text("今天复习 ").foregroundStyle(Palette.txt)
             + Text("\(rv)").foregroundStyle(Palette.teal)
             + Text(" 个词").foregroundStyle(Palette.txt))
                .font(Typo.title)
        } else {
            Text("今天的任务完成了")
                .font(Typo.title)
                .foregroundStyle(Palette.ok)
        }
    }

    /// 主任务卡里的队列小块：图标 + 大数字（带单位）+ 标签 + 一行解释。
    private func queueBlock(icon: String, color: Color, n: Int,
                            title: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(Circle().fill(color.opacity(0.15)))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(n)")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .foregroundStyle(Palette.txt)
                    .monospacedDigit()
                Text("词").font(Typo.caption.weight(.semibold)).foregroundStyle(Palette.txt3)
            }
            Text(title).font(Typo.caption.weight(.semibold)).foregroundStyle(Palette.txt2)
            Text(note).font(Typo.caption2).foregroundStyle(Palette.txt3)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .fill(Palette.ink700.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Palette.line, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(n) 词，\(note)")
    }

    // MARK: - 今日数据

    private func statsSection(done: Int, accText: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("今日数据")
            HStack(spacing: 10) {
                StatTile("\(done)", "今日已学", color: Palette.teal,
                         icon: "checkmark.circle.fill", unit: "词")
                StatTile(accText, "今日正确率", color: Palette.accent,
                         icon: "target", unit: accText == "—" ? nil : "%")
                StatTile("\(model.progress.streak.count)", "连续打卡", color: Palette.orange,
                         icon: "flame.fill", unit: "天")
            }
        }
    }

    // MARK: - 当前词书

    private func bookSection(_ book: Book, learned: Int, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("当前词书")
                Spacer()
                Text("累计学过 \(model.progress.cards.count) 词（全部词书）")
                    .font(Typo.caption2).foregroundStyle(Palette.txt3)
            }
            Button {
                model.selectedTab = .books
                model.detailBook = book.id
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text(String(book.title.prefix(1)))
                            .font(Typo.headline).foregroundStyle(Palette.inkOnAccent)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(accent))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(book.title).font(Typo.headline).foregroundStyle(Palette.txt)
                            Text("\(book.wordCount) 词、\(book.unitCount) 单元、已学 \(learned)")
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
            .buttonStyle(.plain)
            .pressable()
            .accessibilityLabel("\(book.title)，共 \(book.wordCount) 词，已学 \(learned)")
        }
    }

    private func ctaSubtitle(plan: SessionPlan, total: Int) -> String {
        if total > 0 {
            let mins = max(1, Int((Double(plan.rounds) * 0.7).rounded()))
            return "\(plan.rounds) 局配对，\(plan.cap) 词，约 \(mins) 分钟"
        }
        return "自由复习 \(plan.rounds) 局，不占今日额度"
    }

    // MARK: - 新手指引

    private var howToPlay: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("玩法说明")
            step(1, "先点左边的英文卡", "点整张卡就会朗读；安静场合可在设置里关掉点卡发音")
            step(2, "再点右边对应的中文", "两列顺序分别打乱，位置不是线索")
            step(3, "答对即配对，答错不惩罚", "不限次数，答错只中断连击")
        }
        .padding(16)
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
}
