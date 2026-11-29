import SwiftUI

/// 结算：成绩四宫格 + 本轮词表（可点发音）+ FSRS 排期说明 + 再来一轮。
struct ResultView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let r = model.lastResult {
            let book = model.lexicon.book(r.book)
            let accent = book.map { Palette.bookAccent($0.accentHex) } ?? Palette.accent
            let ctx = model.queueContext()
            let words = model.lexicon.words(r.book)
            let rn = min(ctx.remainingNew, SessionPlanner.newWords(words, book: r.book, ctx: ctx).count)
            let rv = min(ctx.remainingReview, SessionPlanner.dueWords(words, book: r.book, ctx: ctx).count)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: r.partial ? "flag.circle.fill" : "checkmark.seal.fill")
                            .font(.system(size: 42, weight: .semibold))
                            .foregroundStyle(r.partial ? Palette.amber : Palette.ok)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.title).font(Typo.largeTitle)
                                .foregroundStyle(r.partial ? Palette.amber : Palette.ok)
                            Text("\(book?.title ?? r.book)，\(r.rounds) 局配对" + (r.partial ? "，提前退出" : ""))
                                .font(Typo.footnote).foregroundStyle(Palette.txt3)
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                        GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        StatTile("\(r.learned.count)", "本轮学过", color: accent,
                                 icon: "rectangle.stack.fill", unit: "词")
                        StatTile("\(Int((r.accuracy * 100).rounded()))", "正确率", color: Palette.teal,
                                 icon: "target", unit: "%")
                        StatTile("\(r.best)", "最佳连击", color: Palette.orange,
                                 icon: "flame.fill", unit: "次")
                        StatTile(formatDuration(r.ms), "用时", color: Palette.blue,
                                 icon: "clock.fill")
                    }

                    HStack {
                        Eyebrow("本轮词表")
                        Spacer()
                        Text("点行试听，点右侧按钮看词卡").font(Typo.caption2).foregroundStyle(Palette.txt3)
                    }
                    VStack(spacing: 8) {
                        ForEach(r.learned, id: \.self) { key in
                            if let w = model.lexicon.word(key) {
                                wordRow(w, rating: r.ratings[key] ?? 3)
                            }
                        }
                    }

                    srsNote(r)

                    PrimaryButton(
                        (rn + rv) > 0 ? "再来一轮" : "自由复习",
                        subtitle: (rn + rv) > 0 ? "今日还剩 \(rn) 个新词，\(rv) 个待复习" : "今日队列已清空，进入自由复习",
                        color: accent
                    ) {
                        Task { await model.startSession(book: r.book, free: (rn + rv) <= 0) }
                    }

                    Button {
                        model.showResult = false
                        model.selectedTab = .home
                    } label: {
                        Text("回到今日")
                            .font(Typo.footnote.weight(.semibold))
                            .foregroundStyle(Palette.txt2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .pressable()
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 20)
                .padding(.bottom, 34)
                .frame(maxWidth: 660, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Palette.ink900.ignoresSafeArea())
        } else {
            Palette.ink900.ignoresSafeArea()
        }
    }

    private func wordRow(_ w: Word, rating: Int) -> some View {
        let color: Color = {
            switch rating {
            case 1: return Palette.danger
            case 2: return Palette.amber
            case 4: return Palette.teal
            default: return Palette.ok
            }
        }()
        let label = ["", "生疏", "模糊", "记得", "秒答"][clamp(rating, 1, 4)]
        // 发音与打开详情拆开：点行内区域只朗读，点行尾 info 按钮才弹词卡，
        // 避免「只想听发音却被弹层打断」的语义污染。
        return HStack(spacing: 8) {
            Button {
                model.speakWord(w)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.term).font(Typo.headline).foregroundStyle(Palette.txt)
                        Text(w.sense).font(Typo.caption).foregroundStyle(Palette.txt3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Chip(label, color: color)
                    Image(systemName: "speaker.wave.2")
                        .font(.caption).foregroundStyle(Palette.txt3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pressable()
            .accessibilityLabel("朗读 \(w.term)，评级 \(label)")

            detailButton(w)
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassPanel(radius: Metrics.chipRadius, tint: Palette.ink700)
    }

    /// 行尾的词卡详情入口，与发音手势分离。
    private func detailButton(_ w: Word) -> some View {
        Button {
            model.detailWord = w
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Palette.txt3)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pressable()
        .accessibilityLabel("查看 \(w.term) 的词卡详情")
    }

    private func srsNote(_ r: SessionResult) -> some View {
        let now = Date().timeIntervalSince1970 * 1000
        let dues = r.learned.compactMap { model.progress.cards[$0] }.sorted { $0.due < $1.due }
        let soon = dues.filter { $0.due - now < kDay }.count
        let later = dues.count - soon
        return VStack(alignment: .leading, spacing: 7) {
            Eyebrow("复习安排")
            if let first = dues.first {
                Text("\(soon) 个词将在 24 小时内再次出现，其余 \(later) 个间隔更久，最近一次 \(fmtDue(first.due))。")
                    .font(Typo.footnote).foregroundStyle(Palette.txt2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("这一轮没有产生新的复习安排。")
                    .font(Typo.footnote).foregroundStyle(Palette.txt3)
            }
            Text("答错的词 2 分钟后重考；连续答对，复习间隔自动拉长。")
                .font(Typo.caption).foregroundStyle(Palette.txt3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .glassPanel(radius: Metrics.cardRadius, tint: Palette.ink700)
    }
}

func fmtDue(_ ms: Millis) -> String {
    let delta = ms - Date().timeIntervalSince1970 * 1000
    if delta <= 0 { return "现在" }
    let mins = Int(delta / kMinute)
    if mins < 60 { return "\(max(1, mins)) 分钟后" }
    let hours = mins / 60
    if hours < 24 { return "\(hours) 小时后" }
    let days = hours / 24
    if days < 30 { return "\(days) 天后" }
    return "\(days / 30) 个月后"
}