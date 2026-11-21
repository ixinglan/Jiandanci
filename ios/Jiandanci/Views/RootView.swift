import SwiftUI

/// 启动与自检屏。P3 阶段先把它跑通，验证「词库进 Bundle → 读取 → 出题 → 落库」整条链路；
/// 七屏 UI 完成后这里会退到设置页的「内容体检」入口。
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var audit: ContentAudit.Result?
    @State private var auditing = false

    var body: some View {
        ZStack {
            Palette.ink900.ignoresSafeArea()
            switch model.phase {
            case .loading:
                VStack(spacing: 14) {
                    ProgressView().tint(Palette.accent)
                    Text("正在载入词库…").font(Typo.callout).foregroundStyle(Palette.txt2)
                }
            case .failed(let message):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle).foregroundStyle(Palette.danger)
                    Text("启动失败").font(Typo.title).foregroundStyle(Palette.txt)
                    Text(message).font(Typo.footnote).foregroundStyle(Palette.txt2)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
            case .ready:
                ready
            }
        }
    }

    private var ready: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                bookList
                auditPanel
                logPanel
            }
            .padding(Metrics.gutter)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("简单词").font(Typo.largeTitle).foregroundStyle(Palette.txt)
            Text("Match · Learn · Repeat")
                .font(Typo.caption).foregroundStyle(Palette.txt3)
            Text("\(model.lexicon.totalWords) 词 · \(model.lexicon.books.count) 本词书 · 纯离线")
                .font(Typo.footnote).foregroundStyle(Palette.txt2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bookList: some View {
        VStack(spacing: 10) {
            ForEach(model.lexicon.books) { book in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Palette.bookAccent(book.accentHex))
                        .frame(width: 4, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(book.title).font(Typo.headline).foregroundStyle(Palette.txt)
                        Text(book.subtitle).font(Typo.caption).foregroundStyle(Palette.txt3)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(book.wordCount)").font(Typo.headline).foregroundStyle(Palette.txt)
                        Text("\(book.unitCount) 单元").font(Typo.caption).foregroundStyle(Palette.txt3)
                    }
                }
                .padding(14)
                .glassPanel(radius: Metrics.cardRadius)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var auditPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("内容体检").font(Typo.headline).foregroundStyle(Palette.txt)
            Text("用管线同一套算法随机构局，检查同屏歧义")
                .font(Typo.caption).foregroundStyle(Palette.txt3)

            Button {
                runAudit()
            } label: {
                HStack {
                    if auditing { ProgressView().tint(Palette.paperInk) }
                    Text(auditing ? "压测中…" : "运行 3,000 局歧义压测")
                        .font(Typo.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.plain)
            .background(Palette.accent, in: RoundedRectangle(cornerRadius: Metrics.chipRadius))
            .foregroundStyle(Palette.paperInk)
            .disabled(auditing)

            if let a = audit {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.lexicon.books) { book in
                        if let p = a.per[book.id] {
                            HStack {
                                Text(book.title).font(Typo.footnote).foregroundStyle(Palette.txt2)
                                Spacer()
                                Text("\(p.rounds) 局").font(Typo.caption).foregroundStyle(Palette.txt3)
                                Text("失败 \(p.failed)").font(Typo.caption)
                                    .foregroundStyle(p.failed == 0 ? Palette.ok : Palette.danger)
                                Text("歧义 \(p.ambiguous)").font(Typo.caption)
                                    .foregroundStyle(p.ambiguous == 0 ? Palette.ok : Palette.danger)
                            }
                        }
                    }
                    Divider().overlay(Palette.line)
                    Text("\(a.passed ? "✅" : "❌") 共 \(a.rounds) 局 · 歧义对 \(a.ambiguous) · 出题失败 \(a.failed) · 耗时 \(Int(a.ms)) ms")
                        .font(Typo.footnote)
                        .foregroundStyle(a.passed ? Palette.ok : Palette.danger)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    private var logPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("启动日志").font(Typo.headline).foregroundStyle(Palette.txt)
            ForEach(Array(model.bootLog.enumerated()), id: \.offset) { _, line in
                Text(line).font(Typo.phonetic).foregroundStyle(Palette.txt3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    private func runAudit() {
        auditing = true
        let lexicon = model.lexicon
        Task.detached(priority: .userInitiated) {
            let result = ContentAudit.run(wordsByBook: lexicon.wordsByBook, rounds: 3000, seed: 20_261_117)
            await MainActor.run {
                audit = result
                auditing = false
            }
        }
    }
}