import SwiftUI

/// 设置。P1 先立骨架，P2 补齐发音、计划、数据三组全部功能。
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showBootLog = false

    var body: some View {
        ScreenScaffold("设置", subtitle: "发音 · 学习计划 · 数据") {
            aboutBox

            if !model.bootLog.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showBootLog.toggle() }
                } label: {
                    SectionTitle("启动自检", trailing: showBootLog ? "收起" : "展开")
                }
                .buttonStyle(.plain)

                if showBootLog {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(model.bootLog.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(Typo.phonetic)
                                .foregroundStyle(Palette.txt3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(13)
                    .glassPanel(radius: Metrics.cardRadius)
                }
            }
        }
    }

    private var aboutBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("关于")
            Text("简单词 · 1.0")
                .font(Typo.headline)
                .foregroundStyle(Palette.txt)
            Text("\(model.lexicon.totalWords) 词 · \(model.lexicon.books.count) 本词书 · 纯离线")
                .font(Typo.footnote)
                .foregroundStyle(Palette.txt2)
            Text("词库 ECDICT · MIT License。不收集任何数据，学习进度只存在这台设备上。")
                .font(Typo.caption)
                .foregroundStyle(Palette.txt3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(tint: Palette.ink700)
    }
}
