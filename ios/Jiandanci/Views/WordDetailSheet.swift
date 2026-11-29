import SwiftUI

/// 词卡详情。结算页、生词本、任何单词行点开都能看到同一份信息。
/// 只读词库 + 只读进度；唯一写操作是生词本开关。
struct WordDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let word: Word

    private var card: ReviewCard? { model.progress.cards[word.key] }
    private var starred: Bool { model.progress.starred.contains(word.key) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                speakRow
                senseBox
                metaBox
                actions
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 18)
            .padding(.bottom, 28)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Palette.ink900.ignoresSafeArea())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(word.term)
                    .font(Typo.largeTitle)
                    .foregroundStyle(Palette.txt)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                stateChip
            }
            HStack(spacing: 7) {
                if !word.phonetic.isEmpty {
                    Text(word.phoneticDisplay)
                        .font(Typo.phonetic)
                        .foregroundStyle(Palette.txt2)
                }
                if !word.pos.isEmpty {
                    Chip(word.pos, color: Palette.txt2)
                }
                Chip(word.bookID.uppercased(), color: Palette.bookAccent(
                    model.lexicon.book(word.bookID)?.accentHex ?? ""
                ))
            }
        }
    }

    private var stateChip: some View {
        let label = card?.stateLabel ?? "新词"
        let color: Color = {
            guard let card else { return Palette.info }
            switch card.state {
            case 0: return Palette.danger
            case 1: return Palette.amber
            case 2: return Palette.blue
            default: return Palette.ok
            }
        }()
        return Chip(label, color: color, filled: true)
    }

    private var speakRow: some View {
        HStack(spacing: 10) {
            speakButton("美式朗读", lang: "en-US")
            speakButton("英式朗读", lang: "en-GB")
        }
    }

    private func speakButton(_ title: String, lang: String) -> some View {
        // 高亮当前全局口音对应的按钮，避免两个按钮看起来「都一样」。
        let active = model.settings.accent == lang
        return Button {
            model.speech.speak(word.term, key: word.key, lang: lang)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "speaker.wave.2.fill")
                Text(title)
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .heavy))
                }
            }
            .font(Typo.footnote.weight(.semibold))
            .foregroundStyle(active ? Palette.inkOnAccent : Palette.txt)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: Metrics.chipRadius, style: .continuous)
                    .fill(active ? Palette.accent : Palette.ink600)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.chipRadius, style: .continuous)
                    .strokeBorder(active ? Palette.accent : Palette.line, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + (active ? "（当前口音）" : ""))
    }

    private var senseBox: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("主要释义")
                .font(Typo.caption.weight(.semibold))
                .foregroundStyle(Palette.txt3)
            Text(word.sense)
                .font(.system(.title3, design: .default, weight: .semibold))
                .foregroundStyle(Palette.txt)
            if !word.altSenses.isEmpty {
                Divider().overlay(Palette.line)
                Text("其它释义")
                    .font(Typo.caption.weight(.semibold))
                    .foregroundStyle(Palette.txt3)
                FlowText(items: word.altSenses)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(tint: Palette.ink700)
    }

    private var metaBox: some View {
        VStack(spacing: 0) {
            metaRow("掌握度", card?.stateLabel ?? "尚未学习")
            Divider().overlay(Palette.line)
            metaRow("复习次数", "\(card?.reps ?? 0) 次")
            Divider().overlay(Palette.line)
            metaRow("失误次数", "\(card?.lapses ?? 0) 次")
            Divider().overlay(Palette.line)
            metaRow("下次复习", card.map { fmtDue($0.due) } ?? "学完第一遍后安排")
        }
        .padding(.horizontal, 15)
        .glassPanel(tint: Palette.ink700)
    }

    private func metaRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(Typo.footnote)
                .foregroundStyle(Palette.txt2)
            Spacer()
            Text(value)
                .font(Typo.footnote.weight(.medium).monospacedDigit())
                .foregroundStyle(Palette.txt)
        }
        .padding(.vertical, 12)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    await model.toggleStar(word.key)
                    model.toast(starred ? "已移出生词本" : "已加入生词本",
                                starred ? .info : .ok)
                }
            } label: {
                Text(starred ? "移出生词本" : "加入生词本")
                    .font(Typo.footnote.weight(.semibold))
                    .foregroundStyle(starred ? Palette.amber : Palette.txt)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: Metrics.chipRadius, style: .continuous)
                            .fill(Palette.ink600)
                    )
            }
            .buttonStyle(.plain)

            Button {
                dismiss()
            } label: {
                Text("关闭")
                    .font(Typo.footnote.weight(.semibold))
                    .foregroundStyle(Palette.inkOnAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: Metrics.chipRadius, style: .continuous)
                            .fill(Palette.accent)
                    )
            }
            .buttonStyle(.plain)
        }
    }
}

/// 简单的自动换行标签组。释义通常 1–3 条，不需要高复杂度的流式布局。
struct FlowText: View {
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(Palette.txt3)
                        .frame(width: 4, height: 4)
                    Text(item)
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.txt2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
