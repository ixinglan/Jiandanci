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
    @State private var showResetConfirm = false
    @State private var showBootLog = false
    @State private var showDiagnostic = false

    var body: some View {
        ScreenScaffold("设置", subtitle: "外观 · 发音 · 学习计划 · 数据") {
            appearanceSection
            speechSection
            planSection
            dataSection
            aboutSection
        }
        .sheet(isPresented: $showResetConfirm) {
            ResetConfirmSheet()
                .environment(model)
                .presentationDetents([.fraction(0.72)])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            rateDraft = model.settings.rate
            // 用户可能刚从系统设置下载完音色，回到本页强制刷新一次
            model.speech.refreshVoices()
        }
        .sheet(isPresented: $showAudit) {
            ContentAuditSheet()
                .environment(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(items: [file.url])
        }
    }

    // MARK: - 外观

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("外观")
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
            Eyebrow("发音")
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
        VStack(alignment: .leading, spacing: 10) {
            if voiceList.isEmpty {
                Text("这台手机上还没检测到英语音色，按下面的步骤下载后会自动出现在这里。")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.txt3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                voiceGroup("自动", voices: [nil])
                ForEach(genderGroups, id: \.0) { group in
                    voiceGroup(group.0, voices: group.1)
                }
            }
            downloadHint
            diagnosticSection
        }
        .padding(.vertical, 11)
    }

    /// 女声 / 男声分组，组内按自然度排序，每组第一名标「推荐」。
    private var genderGroups: [(String, [AVSpeechSynthesisVoice?])] {
        let groups = ["女声", "男声", "其他"]
        return groups.map { g in
            (g, voiceList.filter { SpeechService.genderLabel($0) == g }.map { Optional($0) })
        }.filter { !$0.1.isEmpty }
    }

    private func voiceGroup(_ title: String, voices: [AVSpeechSynthesisVoice?]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(Palette.txt3)
            FlexChips {
                ForEach(voices.indices, id: \.self) { i in
                    let v = voices[i]
                    voiceChip(v, title: v.map { model.speech.info($0).base } ?? "自动推荐",
                              subtitle: chipSubtitle(v, index: i),
                              recommended: title != "自动" && i == 0)
                }
            }
        }
    }

    private func chipSubtitle(_ voice: AVSpeechSynthesisVoice?, index: Int) -> String {
        guard let voice else { return "系统选最优" }
        let info = model.speech.info(voice)
        let tag = info.isSiri ? "Siri · " : ""
        return info.quality == "标准" ? "\(tag)标准音质" : "\(tag)\(info.quality)音质"
    }

    private func voiceChip(_ voice: AVSpeechSynthesisVoice?, title: String,
                           subtitle: String, recommended: Bool) -> some View {
        let selected = voice == nil ? savedVoiceID == nil : savedVoiceID == voice?.identifier
        return Button {
            selectVoice(voice)
        } label: {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(Typo.caption.weight(.semibold))
                            .lineLimit(1)
                        if recommended {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(selected ? Palette.inkOnAccent.opacity(0.85) : Palette.ok)
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 9, weight: .medium))
                        .opacity(0.78)
                        .lineLimit(1)
                }
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 13))
                    .opacity(selected ? 1 : 0.55)
            }
            .foregroundStyle(selected ? Palette.inkOnAccent : Palette.txt2)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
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
        .accessibilityLabel("音色 \(title)，\(subtitle)，点按试听并选用")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 离线 App 不能代用户下载音色，只能把系统设置路径讲清楚。
    /// 关键：Siri 专用声音与「朗读内容」的可下载音色是两套东西。
    private var downloadHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.teal)
                VStack(alignment: .leading, spacing: 3) {
                    Text("想要更像真人的发音？")
                        .font(Typo.caption.weight(.semibold))
                        .foregroundStyle(Palette.txt2)
                    Text("到系统「设置 → 辅助功能 → 朗读内容 → 声音 → 英语」下载「增强」或「高级」音色，回到本页会自动出现。")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.txt3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.bubble.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.amber)
                Text("注意：在「设置 → Siri → Siri 声音」里下载的是 Siri 专用声音，第三方 App 通常读不到。要在本 App 用，请走上面「辅助功能」那条路径。")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.txt3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            .fill(Palette.teal.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            .strokeBorder(Palette.teal.opacity(0.3), lineWidth: 1))
    }

    /// 音色诊断：原样列出系统下发给本 App 的全部声音。
    /// 用户反馈「下载了但没出现」时，打开这里就能判断是系统没下发还是被过滤。
    private var diagnosticSection: some View {
        let rows = model.speech.diagnostics()
        let english = rows.filter(\.english)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showDiagnostic.toggle() }
                model.speech.refreshVoices()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stethoscope")
                        .font(.system(size: 11, weight: .semibold))
                    Text("音色诊断")
                        .font(Typo.caption.weight(.semibold))
                    Text("· 本 App 可见 \(english.count) 个英语声音")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.txt3)
                    Spacer(minLength: 4)
                    Image(systemName: showDiagnostic ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Palette.txt2)
            }
            .buttonStyle(.plain)

            if showDiagnostic {
                VStack(alignment: .leading, spacing: 7) {
                    if rows.isEmpty {
                        Text("系统没有返回任何声音，可尝试重启手机后再回到本页。")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.danger)
                    } else {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(row.excluded ? Palette.txt3 : Palette.ok)
                                        .frame(width: 6, height: 6)
                                    Text(row.title)
                                        .font(Typo.caption.weight(.medium))
                                        .foregroundStyle(row.excluded ? Palette.txt3 : Palette.txt2)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                                Text(row.detail)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(Palette.txt3)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.6)
                            }
                        }
                    }
                }
                .padding(11)
                .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .fill(Palette.ink600.opacity(0.6)))
            }
        }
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
            Eyebrow("学习计划")
            VStack(spacing: 0) {
                SettingsRow("每日新词", detail: "先安排到期复习，再学新词") {
                    StepControl(value: model.settings.dailyNew, canDecrease: model.settings.dailyNew > 5,
                                canIncrease: model.settings.dailyNew < 50,
                                decrease: { changeDailyNew(-5) }, increase: { changeDailyNew(5) })
                }
                divider
                SettingsRow("每日复习上限", detail: "当天做不完的自动往后排") {
                    StepControl(value: model.settings.dailyReview,
                                canDecrease: model.settings.dailyReview > 10,
                                canIncrease: model.settings.dailyReview < 200,
                                decrease: { changeDailyReview(-10) }, increase: { changeDailyReview(10) })
                }
                divider
                SettingsRow("答错惩罚", detail: "答错不扣分、不限次数，只会中断连击，并安排稍后重考") {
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
            Eyebrow("数据")
            VStack(spacing: 0) {
                actionRow(title: "内容体检",
                          detail: "随机模拟 3000 局配对，检查有没有容易混淆的选项",
                          icon: "checkmark.shield",
                          tint: Palette.txt2) {
                    showAudit = true
                }
                divider
                actionRow(title: "导出学习记录",
                          detail: "生成 JSON 文件，用系统分享面板导出",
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
            showResetConfirm = true
        } label: {
            SettingsRow("重置学习进度",
                        detail: "清空记忆卡、生词本与打卡记录，保留当前设置") {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.danger)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开确认弹窗，不会立即删除")
    }

    // MARK: - 关于

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("关于")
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

    private var voiceList: [AVSpeechSynthesisVoice] { model.speech.curated(accentNorm) }

    private var savedVoiceID: String? {
        // 以系统实际安装为准，而不是精选列表——用户之前选过的角色即使被收起也仍然生效
        guard let id = model.settings.voice[accentNorm],
              model.speech.voices.contains(where: { $0.identifier == id }) else { return nil }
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

// MARK: - 重置确认（防误触）

/// 重置学习进度的二次确认弹窗。
/// 设计原则：默认安全——确认按钮先禁用 3 秒并显示倒计时，
/// 用户必须读完清单、主动点红色按钮才会真正删除；取消按钮始终在最顺手的位置。
struct ResetConfirmSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var countdown = 3
    @State private var resetting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Palette.danger)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Palette.danger.opacity(0.14)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("清空全部学习记录？").font(Typo.title).foregroundStyle(Palette.txt)
                    Text("此操作不可撤销").font(Typo.footnote).foregroundStyle(Palette.danger)
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                label("将永久删除", color: Palette.danger, icon: "trash.fill")
                bullet("每个单词的记忆状态和复习安排")
                bullet("生词本里收藏的单词")
                bullet("连续打卡、每日统计和所有学习记录")
                label("会保留", color: Palette.ok, icon: "checkmark.circle.fill")
                bullet("发音、主题、每日学习额度等设置")
            }

            Text("建议先在本页用「导出学习记录」存一份备份，再执行重置。")
                .font(Typo.caption)
                .foregroundStyle(Palette.txt3)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                Button {
                    Task {
                        resetting = true
                        await model.resetAll()
                        model.toast("学习记录已清空", .ok)
                        dismiss()
                    }
                } label: {
                    Text(countdown > 0 ? "请先阅读 \(countdown) 秒" : "我确认清空，不可恢复")
                        .font(Typo.headline)
                        .foregroundStyle(Palette.inkOnAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                                .fill(countdown > 0 ? Palette.ink400 : Palette.danger)
                        )
                }
                .buttonStyle(.plain)
                .disabled(countdown > 0 || resetting)

                Button {
                    dismiss()
                } label: {
                    Text("取消，保留记录")
                        .font(Typo.footnote.weight(.semibold))
                        .foregroundStyle(Palette.txt2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .disabled(resetting)
            }
        }
        .padding(20)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ink900.ignoresSafeArea())
        .task {
            // 弹窗出现后才开始倒计时；离开页面 task 自动取消，不会残留计时器。
            while countdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                countdown -= 1
            }
        }
    }

    private func label(_ text: String, color: Color, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            Text(text).font(Typo.caption.weight(.bold))
        }
        .foregroundStyle(color)
        .padding(.top, 2)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(Palette.txt3).frame(width: 4, height: 4).padding(.top, 7)
            Text(text).font(Typo.footnote).foregroundStyle(Palette.txt2)
        }
    }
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
                    Text("随机模拟 3000 局配对，检查每一局里会不会出现两个中文都能对应同一个单词的情况。")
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
