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

        ScreenScaffold("进度", subtitle: "数据只存在本机") {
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
                        // 宽度按实际轨道自适应，旧实现硬编码 *300 在 SE 窄屏会溢出。
                        GeometryReader { geo in
                            HStack(spacing: 2) {
                                ForEach(0..<4, id: \.self) { i in
                                    if counts[i] > 0 {
                                        Rectangle().fill(stateColors[i])
                                            .frame(width: max(3, geo.size.width * CGFloat(counts[i]) / CGFloat(total)))
                                    }
                                }
                            }
                            .clipShape(Capsule())
                        }
                    }

                if cards.isEmpty {
                    Text("还没有学习记录，到今日页开始第一局。")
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

    /// 把 FSRS 的 state/stability 规则翻译给用户：不讲算法，只讲掌握标准。
    private var masteryExplainer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("掌握标准")
                .font(Typo.caption.weight(.bold))
                .foregroundStyle(Palette.txt2)
            Text("一个词连续答对后，下次复习会排到 21 天以后；中途答错回到生疏，重新安排复习。")
                .font(Typo.caption)
                .foregroundStyle(Palette.txt3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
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
        // 发音与打开详情拆开：点行内区域只朗读，点行尾 info 按钮才弹词卡。
        return HStack(spacing: 8) {
            Button {
                model.speakWord(w)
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pressable()
            .accessibilityLabel("朗读 \(w.term)，\(due)到期")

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
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Palette.ink600.opacity(0.7)))
    }
}