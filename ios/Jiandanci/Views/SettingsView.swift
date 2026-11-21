import AVFAudio
import SwiftUI
import UIKit

/// 设置：发音、学习计划、数据、关于。
/// 所有改动都走 `AppModel.updateSettings`，写库与发音服务同步在同一个出口完成。
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var rateDraft: Double = 0.85
    @State private var showAudit = false
    @State private var exportFile: ExportFile?
    @State private var resetArmed = false
    @State private var resetTask: Task<Void, Never>?
    @State private var showBootLog = false

    var body: some View {
        ScreenScaffold("设置", subtitle: "外观 · 发音 · 学习计划 · 数据") {
            appearanceSection
            speechSection
            planSection
            dataSection
            aboutSection
        }
        .onAppear { rateDraft = model.settings.rate }
        .sheet(isPresented: $showAudit) {
            ContentAuditSheet()
                .environment(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(items: [file.url])
        }
        .onDisappear {
            resetTask?.cancel()
            resetArmed = false
        }
    }

    // MARK: - 外观

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("外观")
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("主题")
                        .font(Typo.footnote.weight(.semibold))
                        .foregroundStyle(Palette.txt)
                    Text("跟随系统，或固定使用亮色 / 暗色；切换立即生效")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.txt3)
                }
                ThemeSegmented(value: model.settings.theme, onChange: setTheme)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .glassPanel(tint: Palette.ink700)
        }
    }

    // MARK: - 发音

    private var speechSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("发音")
            VStack(spacing: 0) {
                SettingsRow("发音口音", detail: "全局统一，词卡与配对局都生效") {
                    AccentSegmented(value: model.settings.accent, onChange: setAccent)
                }
                divider
                voiceRow
                divider
                voiceStrip
                divider
                SettingsRow("点卡即发音", detail: "点击左列单词卡时立即朗读；中文释义卡不朗读") {
                    Toggle("点卡即发音", isOn: Binding(
                        get: { model.settings.tapToSpeak },
                        set: { value in
                            Task { await model.updateSettings { $0.tapToSpeak = value } }
                        }))
                        .labelsHidden()
                        .tint(Palette.accent)
                }
                divider
                rateRow
                divider
                SettingsRow("音效", detail: "选中 / 配对成功 / 答错 / 结算的反馈音") {
                    Toggle("音效", isOn: Binding(
                        get: { model.settings.sound },
                        set: { value in
                            Task {
                                await model.updateSettings { $0.sound = value }
                                if value { SoundFX.shared.preview() }
                            }
                        }))
                        .labelsHidden()
                        .tint(Palette.accent)
                }
            }
            .padding(.horizontal, 14)
            .glassPanel(tint: Palette.ink700)
        }
    }

    private var voiceRow: some View {
        SettingsRow("音色", detail: currentVoiceLabel) {
            Button {
                model.speech.preview(savedVoiceID)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "speaker.wave.2.fill")
                    Text("试听")
                }
                .font(Typo.caption.weight(.semibold))
                .foregroundStyle(Palette.txt)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Capsule().fill(Palette.ink600))
                .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(voiceList.isEmpty)
        }
    }

    private var voiceStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    voiceChip(nil, title: "自动", subtitle: voiceList.isEmpty ? "无可用音色" : "推荐")
                    ForEach(voiceList.indices, id: \.self) { index in
                        let voice = voiceList[index]
                        voiceChip(voice, title: model.speech.info(voice).base,
                                  subtitle: subtitle(for: voice, index: index))
                    }
                }
                .padding(.vertical, 2)
            }
            Text(voiceNote)
                .font(Typo.caption)
                .foregroundStyle(Palette.txt3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 11)
    }

    private func subtitle(for voice: AVSpeechSynthesisVoice, index: Int) -> String {
        let info = model.speech.info(voice)
        let quality = info.quality == "标准" ? "" : " · \(info.quality)"
        return (index == 0 ? "★ 推荐" : info.language.uppercased()) + quality
    }

    private func voiceChip(_ voice: AVSpeechSynthesisVoice?, title: String, subtitle: String) -> some View {
        let selected = voice == nil ? savedVoiceID == nil : savedVoiceID == voice?.identifier
        return Button {
            selectVoice(voice)
        } label: {
            VStack(spacing: 1) {
                Text(title)
                    .font(Typo.caption.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 9, weight: .medium))
                    .opacity(0.75)
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Palette.inkOnAccent : Palette.txt2)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? Palette.accent : Palette.ink600)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? .clear : Palette.line, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("音色 \(title)，\(subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var rateRow: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("朗读语速")
                        .font(Typo.footnote.weight(.semibold))
                        .foregroundStyle(Palette.txt)
                    Text("建议 0.80–0.90，太快听不清尾音")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.txt3)
                }
                Spacer(minLength: 8)
                Text(String(format: "%.2f×", rateDraft))
                    .font(Typo.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Palette.accent)
            }
            Slider(value: $rateDraft, in: 0.5...1.2, step: 0.05) { editing in
                guard !editing else { return }
                let value = rateDraft
                Task { await model.updateSettings { $0.rate = value } }
            }
            .tint(Palette.accent)
            .onChange(of: rateDraft) { _, value in
                // 拖动过程中先让下一次朗读用上新速度，松手才落库。
                model.speech.rate = value
            }
        }
        .padding(.vertical, 11)
    }

    // MARK: - 学习计划

    private var planSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("学习计划")
            VStack(spacing: 0) {
                SettingsRow("每日新词", detail: "到期复习优先，剩余配额给新词") {
                    StepControl(value: model.settings.dailyNew, canDecrease: model.settings.dailyNew > 5,
                                canIncrease: model.settings.dailyNew < 50,
                                decrease: { changeDailyNew(-5) }, increase: { changeDailyNew(5) })
                }
                divider
                SettingsRow("每日复习上限", detail: "超出部分自动顺延，不堆积成山") {
                    StepControl(value: model.settings.dailyReview,
                                canDecrease: model.settings.dailyReview > 10,
                                canIncrease: model.settings.dailyReview < 200,
                                decrease: { changeDailyReview(-10) }, increase: { changeDailyReview(10) })
                }
                divider
                SettingsRow("答错惩罚", detail: "不扣心心、不限次数：断连击 + 记 Again + 稍后重考") {
                    Chip("畅学模式", color: Palette.ok)
                }
            }
            .padding(.horizontal, 14)
            .glassPanel(tint: Palette.ink700)
        }
    }

    // MARK: - 数据

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("数据")
            VStack(spacing: 0) {
                actionRow(title: "内容体检",
                          detail: "用管线同一套算法随机构局，检查同屏歧义",
                          icon: "checkmark.shield",
                          tint: Palette.txt2) {
                    showAudit = true
                }
                divider
                actionRow(title: "导出学习记录",
                          detail: "生成 JSON 并通过系统面板分享（V1 无云同步）",
                          icon: "square.and.arrow.up",
                          tint: Palette.txt2) {
                    export()
                }
                divider
                resetRow
            }
            .padding(.horizontal, 14)
            .glassPanel(tint: Palette.ink700)
        }
    }

    private func actionRow(title: String, detail: String, icon: String,
                           tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingsRow(title, detail: detail) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .buttonStyle(.plain)
    }

    private var resetRow: some View {
        Button {
            resetTapped()
        } label: {
            SettingsRow(resetArmed ? "再点一次，确认清空" : "重置学习进度",
                        detail: resetArmed ? "此操作不可撤销 · 3 秒后自动取消"
                                           : "清空卡片状态、复习日志与连胜，保留设置") {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.danger)
            }
            .overlay(alignment: .leading) {
                if resetArmed {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Palette.danger)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .offset(x: -10)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 关于

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("关于")
            VStack(alignment: .leading, spacing: 8) {
                Text("简单词 · 1.0")
                    .font(Typo.headline)
                    .foregroundStyle(Palette.txt)
                Text("\(model.lexicon.totalWords) 词 · \(model.lexicon.books.count) 本词书 · 纯离线")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.txt2)
                if let built = model.lexicon.buildInfo["generated_at"] {
                    Text("词库构建于 \(built.prefix(10))")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.txt3)
                }
                Text("词库 ECDICT · MIT License。不收集任何数据，学习进度只存在这台设备上。")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.txt3)
                    .fixedSize(horizontal: false, vertical: true)

                if !model.bootLog.isEmpty {
                    Divider().overlay(Palette.line).padding(.vertical, 2)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showBootLog.toggle() }
                    } label: {
                        HStack {
                            Text("启动自检")
                                .font(Typo.caption.weight(.semibold))
                                .foregroundStyle(Palette.txt2)
                            Spacer()
                            Text(showBootLog ? "收起" : "展开")
                                .font(Typo.caption)
                                .foregroundStyle(Palette.txt3)
                        }
                    }
                    .buttonStyle(.plain)
                    if showBootLog {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(model.bootLog.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(Typo.phonetic)
                                    .foregroundStyle(Palette.txt3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPanel(tint: Palette.ink700)
        }
    }

    private var divider: some View {
        Divider().overlay(Palette.line)
    }

    // MARK: - 派生状态

    private var accentNorm: String { SpeechService.normLang(model.settings.accent) }

    private var voiceList: [AVSpeechSynthesisVoice] { model.speech.ranked(accentNorm) }

    private var savedVoiceID: String? {
        guard let id = model.settings.voice[accentNorm],
              voiceList.contains(where: { $0.identifier == id }) else { return nil }
        return id
    }

    private var currentVoiceLabel: String {
        if !model.speech.loaded { return "正在读取系统语音…" }
        guard let voice = model.speech.pick(accentNorm) else {
            return "本机没有可用的英语音色"
        }
        let info = model.speech.info(voice)
        let suffix = savedVoiceID == nil ? " · 自动优选" : ""
        return "\(info.base) · \(info.quality) · \(info.language.uppercased())\(suffix)"
    }

    private var voiceNote: String {
        if !model.speech.loaded { return "正在读取系统语音…" }
        if voiceList.isEmpty {
            return "本机没有可用的英语音色，发音功能已降级。可在「设置 → 辅助功能 → 朗读内容 → 声音」下载英文语音，也可在系统语言设置中添加英语。"
        }
        let blocked = model.speech.noveltyCount
        let base = blocked > 0
            ? "已屏蔽 \(blocked) 个系统特效音色，只保留自然人声。"
            : "本机 \(voiceList.count) 个可用英语音色，按自然度排序。"
        return base + " 点芯片即时试听；想更接近真人，可在系统设置里下载「增强」版音色。"
    }

    // MARK: - 动作

    private func setTheme(_ theme: AppSettings.Theme) {
        guard model.settings.theme != theme else { return }
        Task {
            await model.updateSettings { $0.theme = theme }
            model.toast("外观已切换为「\(theme.label)」", .ok)
        }
    }

    private func setAccent(_ value: String) {
        guard model.settings.accent != value else { return }
        Task {
            await model.updateSettings { $0.accent = value }
            model.speech.preview(savedVoiceID)
            model.toast(value == "en-GB" ? "已切换英式发音" : "已切换美式发音", .ok)
        }
    }

    private func selectVoice(_ voice: AVSpeechSynthesisVoice?) {
        let lang = accentNorm
        let identifier = voice?.identifier
        Task {
            await model.updateSettings { settings in
                if let identifier {
                    settings.voice[lang] = identifier
                } else {
                    settings.voice.removeValue(forKey: lang)
                }
            }
            model.speech.preview(identifier)
        }
    }

    private func changeDailyNew(_ delta: Int) {
        Task {
            await model.updateSettings {
                $0.dailyNew = clamp($0.dailyNew + delta, 5, 50)
            }
        }
    }

    private func changeDailyReview(_ delta: Int) {
        Task {
            await model.updateSettings {
                $0.dailyReview = clamp($0.dailyReview + delta, 10, 200)
            }
        }
    }

    private func export() {
        Task {
            if let url = await model.exportProgress() {
                exportFile = ExportFile(url: url)
            } else {
                model.toast("导出失败，请展开启动自检查看原因", .bad)
            }
        }
    }

    private func resetTapped() {
        if resetArmed {
            resetTask?.cancel()
            resetArmed = false
            Task {
                await model.resetAll()
                model.toast("进度已重置", .ok)
            }
            return
        }
        resetArmed = true
        model.toast("再点一次确认清空进度", .bad)
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            resetArmed = false
        }
    }
}

// MARK: - 小组件

/// 设置分组里的一行：左侧标题 + 说明，右侧控件。
struct SettingsRow<Trailing: View>: View {
    let title: String
    let detail: String?
    var trailing: Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Typo.footnote.weight(.semibold))
                    .foregroundStyle(Palette.txt)
                if let detail {
                    Text(detail)
                        .font(Typo.caption)
                        .foregroundStyle(Palette.txt3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// 美 / 英口音切换。
struct AccentSegmented: View {
    let value: String
    let onChange: (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment("美式", "en-US")
            segment("英式", "en-GB")
        }
        .padding(3)
        .background(Capsule().fill(Palette.ink600))
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("发音口音")
    }

    private func segment(_ title: String, _ tag: String) -> some View {
        let selected = value == tag
        return Button {
            onChange(tag)
        } label: {
            Text(title)
                .font(Typo.caption.weight(.semibold))
                .foregroundStyle(selected ? Palette.inkOnAccent : Palette.txt2)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(selected ? Palette.accent : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 外观切换：跟随系统 / 亮色 / 暗色。
struct ThemeSegmented: View {
    let value: AppSettings.Theme
    let onChange: (AppSettings.Theme) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppSettings.Theme.allCases, id: \.self) { theme in
                segment(theme)
            }
        }
        .padding(3)
        .background(Capsule().fill(Palette.ink600))
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("外观主题")
    }

    private func segment(_ theme: AppSettings.Theme) -> some View {
        let selected = value == theme
        return Button {
            onChange(theme)
        } label: {
            Text(theme.label)
                .font(Typo.caption.weight(.semibold))
                .foregroundStyle(selected ? Palette.inkOnAccent : Palette.txt2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Capsule().fill(selected ? Palette.accent : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 每日额度步进器。
struct StepControl: View {
    let value: Int
    let canDecrease: Bool
    let canIncrease: Bool
    let decrease: () -> Void
    let increase: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            button("minus", enabled: canDecrease, action: decrease)
            Text("\(value)")
                .font(Typo.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.txt)
                .frame(minWidth: 30)
            button("plus", enabled: canIncrease, action: increase)
        }
    }

    private func button(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(enabled ? Palette.txt : Palette.txt3.opacity(0.5))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Palette.ink600))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(icon == "minus" ? "减少" : "增加")
    }
}

struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - 内容体检

struct ContentAuditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var result: ContentAudit.Result?
    @State private var running = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("用与内容管线完全相同的冲突判定，从各词书的真实学习窗口随机构局，逐对检查「两个中文选项是否都能匹配同一个单词」。")
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.txt2)
                        .fixedSize(horizontal: false, vertical: true)

                    if running {
                        HStack(spacing: 10) {
                            ProgressView().tint(Palette.accent)
                            Text("正在跑 3,000 局…")
                                .font(Typo.footnote)
                                .foregroundStyle(Palette.txt2)
                        }
                        .padding(.vertical, 18)
                    } else if let result {
                        ForEach(model.lexicon.books) { book in
                            if let p = result.per[book.id] {
                                HStack(spacing: 8) {
                                    Text(book.title)
                                        .font(Typo.footnote.weight(.semibold))
                                        .foregroundStyle(Palette.txt)
                                    Spacer()
                                    Text("\(p.rounds) 局")
                                        .font(Typo.caption.monospacedDigit())
                                        .foregroundStyle(Palette.txt3)
                                    Text("失败 \(p.failed)")
                                        .font(Typo.caption.monospacedDigit())
                                        .foregroundStyle(p.failed == 0 ? Palette.ok : Palette.danger)
                                    Text("歧义 \(p.ambiguous)")
                                        .font(Typo.caption.monospacedDigit())
                                        .foregroundStyle(p.ambiguous == 0 ? Palette.ok : Palette.danger)
                                }
                                .padding(.vertical, 7)
                            }
                        }
                        Divider().overlay(Palette.line)
                        Text("\(result.passed ? "通过" : "未通过") · 共 \(result.rounds) 局 · 歧义对 \(result.ambiguous) · 出题失败 \(result.failed) · 耗时 \(Int(result.ms)) ms")
                            .font(Typo.footnote.weight(.semibold))
                            .foregroundStyle(result.passed ? Palette.ok : Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Metrics.gutter)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Palette.ink900.ignoresSafeArea())
            .navigationTitle("内容体检")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .font(Typo.footnote.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
        }
        .task { await run() }
    }

    private func run() async {
        running = true
        let words = model.lexicon.wordsByBook
        let out = await Task.detached(priority: .userInitiated) {
            ContentAudit.run(wordsByBook: words, rounds: 3000, seed: 20_261_117)
        }.value
        result = out
        running = false
    }
}

// MARK: - 系统分享面板

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
