import SwiftUI

/// 启动路由。只负责三件事：载入中、载入失败、进入主界面。
/// 词库与进度库都从磁盘读，正常情况几百毫秒内完成。
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Palette.ink900.ignoresSafeArea()
            switch model.phase {
            case .loading:
                loading
            case .failed(let message):
                failure(message)
            case .ready:
                MainTabView()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.phase)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                // 切后台立刻闭嘴，避免锁屏后还在念单词。
                model.speech.stop()
            case .active:
                model.speech.handleInterruptionEnded()
            default:
                break
            }
        }
    }

    private var loading: some View {
        VStack(spacing: 16) {
            brandMark
            ProgressView()
                .tint(Palette.accent)
                .controlSize(.large)
            Text("正在载入词库…")
                .font(Typo.callout)
                .foregroundStyle(Palette.txt2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("正在载入词库")
    }

    private func failure(_ message: String) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Palette.danger)
                Text("启动失败")
                    .font(Typo.title)
                    .foregroundStyle(Palette.txt)
                Text(message)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.txt2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    Task { await model.retryBoot() }
                } label: {
                    Text("重新加载")
                        .font(Typo.headline)
                        .foregroundStyle(Palette.inkOnAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                                .fill(Palette.accent)
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)

                if !model.bootLog.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("启动日志")
                            .font(Typo.caption.weight(.semibold))
                            .foregroundStyle(Palette.txt3)
                        ForEach(Array(model.bootLog.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(Typo.phonetic)
                                .foregroundStyle(Palette.txt3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(14)
                    .glassPanel(radius: Metrics.cardRadius)
                }
            }
            .padding(24)
            .frame(maxWidth: 520)
        }
        .scrollIndicators(.hidden)
    }

    private var brandMark: some View {
        VStack(spacing: 6) {
            Text("简单词")
                .font(Typo.largeTitle)
                .foregroundStyle(Palette.txt)
            Text("Match · Learn · Repeat")
                .font(Typo.caption)
                .foregroundStyle(Palette.txt3)
        }
    }
}
