import SwiftUI

/// 进度：累计/掌握/最长连胜 + 近 7 天热力 + 掌握度分布 + 生词本。
struct ProgressView: View {
    @Environment(AppModel.self) private var model

    private let stateColors: [Color] = [Palette.coral, Palette.amber, Palette.blue, Palette.lime]

    var body: some View {
        let cards = Array(model.progress.cards.values)
        let counts = stateCounts(cards)
        let total = max(1, cards.count)
        let starKeys = model.progress.starred.sorted().filter { model.lexicon.word($0) != nil }

        ScreenScaffold("进度", subtitle: "所有数据只存在这台设备上") {
            HStack(spacing: 10) {
                StatTile("\(cards.count)", "累计学过", color: Palette.accent,
                         icon: "books.vertical.fill", unit: "词")
                StatTile("\(counts[3])", "已掌握", color: Palette.ok,
                         icon: "checkmark.seal.fill", unit: "词")
                StatTile("\(model.progress.streak.best)", "最长连胜", color: Palette.orange,
                         icon: "flame.fill", unit: "天")
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Eyebrow("近 7 天学习量")
                    Spacer()
                    Text("单位：词").font(Typo.caption2).foregroundStyle(Palette.txt3)
                }
                weekChart
            }
            .padding(15)
            .glassPanel(tint: Palette.ink700)

            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("掌握度分布")
                // 没有记录时也保留一条占位轨道，避免出现「空了一块」的困惑。
                Capsule().fill(Palette.ink500.opacity(0.5))
                    .frame(height: 10)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 2) {
                            ForEach(0..<4, id: \.self) { i in
                                if counts[i] > 0 {
                                    Rectangle().fill(stateColors[i])
                                        .frame(width: max(3, CGFloat(counts[i]) / CGFloat(total) * 300))
                                }
                            }
                        }
                        .clipShape(Capsule())
                    }

                if cards.isEmpty {
                    Text("还没有学习记录，去「今日」开始第一局。")
                        .font(Typo.footnote).foregroundStyle(Palette.txt3)
                } else {
                    HStack(spacing: 10) {
                        ForEach(0..<4, id: \.self) { i in
                            HStack(spacing: 4) {
                                Circle().fill(stateColors[i]).frame(width: 7, height: 7)
                                Text(ReviewCard.stateLabels[i])
                                    .font(.system(size: 10)).foregroundStyle(Palette.txt3)
                            }
                        }
                    }
                    masteryExplainer
                }
            }
            .padding(15)
            .glassPanel(tint: Palette.ink700)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Eyebrow("生词本")
                    Spacer()
                    Text("\(starKeys.count) 词").font(Typo.caption2).foregroundStyle(Palette.txt3)
                }
                if starKeys.isEmpty {
                    EmptyState(icon: "star", title: "生词本是空的",
                               detail: "配对时答错的词会自动进这里，\n记牢之后自动移出。")
                } else {
                    ForEach(starKeys.prefix(60), id: \.self) { key in
                        if let w = model.lexicon.word(key) {
                            starRow(w)
                        }
                    }
                    if starKeys.count > 60 {
                        Text("仅显示前 60 个，共 \(starKeys.count) 个。")
                            .font(Typo.caption).foregroundStyle(Palette.txt3)
                    }
                }
            }
            .padding(15)
            .glassPanel(tint: Palette.ink700)

            if let last = model.progress.streak.lastDay {
                Text("最近学习日：\(last)")
                    .font(Typo.caption).foregroundStyle(Palette.txt3)
            }
        }
    }

    private func stateCounts(_ cards: [ReviewCard]) -> [Int] {
        var out = [0, 0, 0, 0]
        for c in cards { out[clamp(c.state, 0, 3)] += 1 }
        return out
    }

    /// 把 FSRS 的 state/stability 规则翻译给用户：不讲算法，只讲「什么情况算掌握」。
    private var masteryExplainer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ok)
                Text("怎么才算「掌握」？")
                    .font(Typo.caption.weight(.bold))
                    .foregroundStyle(Palette.txt2)
            }
            Text("一个词连续答对几次后，系统会把它的下次复习排到 21 天以后——隔这么久你还认得，就算掌握了。中途答错会掉回「生疏」，重新安排复习。")
                .font(Typo.caption)
                .foregroundStyle(Palette.txt3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            .fill(Palette.ok.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            .strokeBorder(Palette.ok.opacity(0.25), lineWidth: 1))
    }

    private var weekChart: some View {
        let cal = Calendar.current
        let today = dayKey()
        var days: [(key: String, n: Int, label: String, isToday: Bool)] = []
        let names = Array("日一二三四五六")
        for i in (0..<7).reversed() {
            let d = cal.date(byAdding: .day, value: -i, to: Date()) ?? Date()
            let k = dayKey(d)
            let st = model.progress.daily[k]
            let wd = cal.component(.weekday, from: d) - 1
            days.append((k, (st?.newCount ?? 0) + (st?.reviewCount ?? 0),
                         String(names[clamp(wd, 0, 6)]), k == today))
        }
        let maxN = max(1, days.map(\.n).max() ?? 1)

        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(days, id: \.key) { d in
                VStack(spacing: 5) {
                    Text(d.n > 0 ? "\(d.n)" : "")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Palette.txt3)
                        .frame(height: 11)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(d.n > 0 ? (d.isToday ? Palette.accent : Palette.blue.opacity(0.55))
                              : Palette.ink500.opacity(0.5))
                        .frame(height: d.n > 0 ? max(8, CGFloat(d.n) / CGFloat(maxN) * 84) : 4)
                    Text(d.label)
                        .font(.system(size: 10, weight: d.isToday ? .bold : .regular))
                        .foregroundStyle(d.isToday ? Palette.accent : Palette.txt3)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(d.key)，\(d.n) 词")
            }
        }
        .frame(height: 122, alignment: .bottom)
    }

    private func starRow(_ w: Word) -> some View {
        let due = model.progress.cards[w.key].map { fmtDue($0.due) } ?? "—"
        return Button {
            model.speakWord(w)
            model.detailWord = w
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.term).font(Typo.headline).foregroundStyle(Palette.txt)
                    Text(w.sense).font(Typo.caption).foregroundStyle(Palette.txt3).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(due).font(Typo.caption.monospacedDigit()).foregroundStyle(Palette.amber)
                Image(systemName: "speaker.wave.2")
                    .font(.caption).foregroundStyle(Palette.txt3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Palette.ink600.opacity(0.7)))
        }
        .pressable()
        .accessibilityLabel("\(w.term)，\(w.sense)，\(due)到期")
    }
}