import AVFAudio
import Foundation
import Observation

/// 点卡即发音。
///
/// 原型阶段踩过的坑在这里必须一次躲开：macOS/浏览器把 Albert、Bad News、Zarvox
/// 这类**特效音色**也报成 `en-US` 且排在最前面，旧实现取第一个，于是美式发音变成鬼叫。
/// iOS 17+ 有系统级 `voiceTraits.isNoveltyVoice`，但我们仍然保留名字黑名单双保险，
/// 并且按「自然度」打分排序，而不是拿 `speechVoices()` 的第一个。
@MainActor
@Observable
public final class SpeechService: NSObject {

    // MARK: 音色偏好（与原型 VOICE_PREF 逐字一致，键名小写）

    static let noveltyNames: Set<String> = [
        "albert", "bad news", "bahh", "bells", "boing", "bubbles", "cellos", "deranged",
        "fred", "good news", "hysterical", "jester", "junior", "kathy", "organ", "pipe organ",
        "princess", "ralph", "superstar", "trinoids", "whisper", "wobble", "zarvox",
    ]

    static let voicePref: [String: [String]] = [
        "en-us": ["ava", "zoe", "noelle", "joelle", "samantha", "allison", "susan", "vicki",
                  "nicky", "aaron", "evan", "nathan", "tom", "alex", "eddy", "reed", "flo",
                  "sandy", "shelley", "rocko", "grandma", "grandpa"],
        "en-gb": ["serena", "kate", "stephanie", "daniel", "oliver", "libby", "sonia",
                  "arthur", "martha", "eddy", "reed", "flo", "sandy", "shelley", "rocko",
                  "grandma", "grandpa"],
    ]

    /// 设置页只展示少量精选角色，避免一长串芯片把用户淹没。
    /// 顺序即推荐顺序；每个角色只取本机已安装的最高音质版本。
    /// 前两位是系统 Siri 自然音色（实测在第三方 App 可用且最自然），第三位为经典兜底。
    static let curatedNames: [String: [String]] = [
        "en-us": ["nicky", "aaron", "samantha"],
        "en-gb": ["martha", "arthur", "serena"],
    ]

    /// 精选列表最多展示几个角色（不含「自动推荐」）。
    static let curatedLimit = 3

    // MARK: 状态

    public private(set) var voices: [AVSpeechSynthesisVoice] = []
    public private(set) var loaded = false
    /// 正在朗读的词 key，UI 用它做呼吸态
    public private(set) var speakingKey: String?
    public private(set) var lastWarning: String?

    public var accent: String = "en-US"
    public var rate: Double = 0.85
    /// 语言 -> 音色 identifier，空表示自动优选
    public var savedVoice: [String: String] = [:]

    private let synthesizer = AVSpeechSynthesizer()
    private let delegate = Delegate()
    private var sessionConfigured = false
    private var token = 0

    public override init() {
        super.init()
        synthesizer.delegate = delegate
        delegate.onFinish = { [weak self] in self?.speakingKey = nil }
        refreshVoices()
        NotificationCenter.default.addObserver(
            self, selector: #selector(voicesChanged),
            name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        // 来电 / 闹钟 / 其它 App 抢占音频时，系统会中断会话。结束时必须重新激活，
        // 否则本 App 后续朗读全部静音，而用户只会觉得「发音坏了」。
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil)
    }

    @objc private nonisolated func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        Task { @MainActor in
            switch type {
            case .began:
                self.stop()
            case .ended:
                self.handleInterruptionEnded()
            @unknown default:
                break
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private nonisolated func voicesChanged() {
        Task { @MainActor in self.refreshVoices() }
    }

    public func refreshVoices() {
        voices = AVSpeechSynthesisVoice.speechVoices()
        loaded = true
    }

    // MARK: - 选音色

    public static func normLang(_ s: String) -> String {
        s.replacingOccurrences(of: "_", with: "-").lowercased()
    }

    public static func baseName(_ v: AVSpeechSynthesisVoice) -> String {
        // "Samantha (Enhanced)" → "Samantha"
        let n = v.name
        if let i = n.firstIndex(where: { $0 == "(" || $0 == "（" }) {
            return String(n[..<i]).trimmingCharacters(in: .whitespaces)
        }
        return n.trimmingCharacters(in: .whitespaces)
    }

    public static func isNovelty(_ v: AVSpeechSynthesisVoice) -> Bool {
        if v.voiceTraits.contains(.isNoveltyVoice) { return true }
        if v.voiceTraits.contains(.isPersonalVoice) { return true }
        let n = baseName(v).lowercased()
        let uri = v.identifier.lowercased().split(whereSeparator: { $0 == "." || $0 == "#" }).last.map(String.init) ?? ""
        return noveltyNames.contains { n == $0 || n.hasPrefix($0 + " ") || uri == $0 || uri == $0.replacingOccurrences(of: " ", with: "") }
    }

    /// 自然度打分。与原型 `Speech.score()` 同构，只是把「名字里带 premium/enhanced」
    /// 换成 iOS 真正的 `quality` 枚举——比字符串匹配可靠。
    public static func score(_ v: AVSpeechSynthesisVoice, lang: String) -> Int {
        if isNovelty(v) { return -1 }
        let l = normLang(v.language), want = normLang(lang)
        guard l.hasPrefix("en") else { return -1 }
        var s: Int
        if l == want { s = 1000 }
        else if l.split(separator: "-").first == want.split(separator: "-").first { s = 420 }
        else { return -1 }

        switch v.quality {
        case .premium: s += 300
        case .enhanced: s += 225
        default: break
        }
        // Siri 自然音色（com.apple.ttsbundle.siri_*）即使是标准档，
        // 听感也明显优于老式 compact 音色，给一个固定加权。
        if Self.isSiriBundle(v) { s += 120 }
        let n = baseName(v).lowercased()
        let prefs = voicePref[want] ?? voicePref["en-us"] ?? []
        if let i = prefs.firstIndex(where: { n == $0 || n.hasPrefix($0 + " ") }) {
            s += 170 - i * 4
        }
        return s
    }

    public func ranked(_ lang: String? = nil) -> [AVSpeechSynthesisVoice] {
        let want = Self.normLang(lang ?? accent)
        return voices
            .map { (v: $0, s: Self.score($0, lang: want)) }
            .filter { $0.s >= 0 }
            .sorted { $0.s != $1.s ? $0.s > $1.s : $0.v.name < $1.v.name }
            .map(\.v)
    }

    /// 展示用列表：同一个人物（同语言 + 同名字）只留音质最好的一个版本，
    /// 避免列表里出现三排 "Samantha"（标准/增强/高级各一条）。
    public func uniqueRanked(_ lang: String? = nil) -> [AVSpeechSynthesisVoice] {
        var best: [String: AVSpeechSynthesisVoice] = [:]
        for v in ranked(lang) {
            let key = Self.normLang(v.language) + "|" + Self.baseName(v).lowercased()
            if let cur = best[key], Self.qualityRank(cur) >= Self.qualityRank(v) { continue }
            best[key] = v
        }
        return best.values.sorted { lhs, rhs in
            let sl = Self.score(lhs, lang: Self.normLang(lang ?? accent))
            let sr = Self.score(rhs, lang: Self.normLang(lang ?? accent))
            if sl != sr { return sl > sr }
            if lhs.gender != rhs.gender { return lhs.gender.rawValue < rhs.gender.rawValue }
            return Self.baseName(lhs) < Self.baseName(rhs)
        }
    }

    private static func qualityRank(_ v: AVSpeechSynthesisVoice) -> Int {
        switch v.quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }

    /// 标识符里带 `siri` 的是系统随 Siri 一起下发的自然音色
    /// （如 com.apple.ttsbundle.siri_Aaron_en-US_compact），不是特效音，应当展示。
    public static func isSiriBundle(_ v: AVSpeechSynthesisVoice) -> Bool {
        v.identifier.lowercased().contains("siri")
    }

    /// 设置页展示用的精选列表：Siri 自然音色优先，其次按白名单角色取，
    /// 总数不超过 `curatedLimit`；白名单角色一个都没装时用高分音色兜底。
    public func curated(_ lang: String? = nil) -> [AVSpeechSynthesisVoice] {
        let want = Self.normLang(lang ?? accent)
        let pool = uniqueRanked(want)
        var pickedIDs: [String] = []

        func add(_ v: AVSpeechSynthesisVoice) {
            guard pickedIDs.count < Self.curatedLimit,
                  !pickedIDs.contains(v.identifier) else { return }
            pickedIDs.append(v.identifier)
        }

        // 1) 本机已装的 Siri 自然音色（音质通常最好）
        for v in pool where Self.isSiriBundle(v) { add(v) }

        // 2) 精选白名单角色，按名单顺序、同角色取最高音质（uniqueRanked 已去重）
        let names = Self.curatedNames[want] ?? Self.curatedNames["en-us"] ?? []
        for name in names {
            if let v = pool.first(where: { Self.baseName($0).lowercased() == name }) {
                add(v)
            }
        }

        // 3) 兜底：iOS 26 精简系统后白名单可能全未安装，用评分最高的补足
        for v in pool { add(v) }

        return pickedIDs.compactMap { id in voices.first { $0.identifier == id } }
    }

    /// 设置页分组用：女声 / 男声 / 其他。
    public static func genderLabel(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.gender {
        case .female: return "女声"
        case .male: return "男声"
        default: return "其他"
        }
    }

    public func pick(_ lang: String? = nil) -> AVSpeechSynthesisVoice? {
        let want = Self.normLang(lang ?? accent)
        if let id = savedVoice[want], let v = voices.first(where: { $0.identifier == id }), !Self.isNovelty(v) {
            return v
        }
        // 自动优选与设置页展示同一套精选顺序，保证「自动」选到的就是列表里最好的那个
        return curated(want).first
    }

    public var noveltyCount: Int {
        voices.filter { Self.normLang($0.language).hasPrefix("en") && Self.isNovelty($0) }.count
    }

    /// 设置页展示用
    public struct VoiceInfo: Sendable, Equatable {
        public var identifier: String
        public var name: String
        public var base: String
        public var language: String
        public var quality: String
        public var gender: String
        public var score: Int
        public var isSiri: Bool
    }

    public func info(_ v: AVSpeechSynthesisVoice) -> VoiceInfo {
        let q: String
        switch v.quality {
        case .premium: q = "高级"
        case .enhanced: q = "增强"
        default: q = "标准"
        }
        return VoiceInfo(identifier: v.identifier, name: v.name, base: Self.baseName(v),
                         language: v.language, quality: q, gender: Self.genderLabel(v),
                         score: Self.score(v, lang: Self.normLang(v.language)),
                         isSiri: Self.isSiriBundle(v))
    }

    /// 诊断行：把系统 `speechVoices()` 的原始信息原样摊开，
    /// 用来回答「我下载的音色为什么没出现」——是系统没下发，还是被本 App 过滤了。
    public struct VoiceDiagnostic: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let detail: String
        public let english: Bool
        public let excluded: Bool
    }

    public func diagnostics() -> [VoiceDiagnostic] {
        let want = Self.normLang(accent)
        return voices.map { v in
            let lang = Self.normLang(v.language)
            let english = lang.hasPrefix("en")
            let novelty = Self.isNovelty(v)
            let traits: [String] = [
                v.voiceTraits.contains(.isNoveltyVoice) ? "特效" : nil,
                v.voiceTraits.contains(.isPersonalVoice) ? "个人声音" : nil,
            ].compactMap { $0 }
            let title = "\(v.name) · \(lang) · \(qualityText(v.quality)) · \(Self.genderLabel(v))"
                + (Self.isSiriBundle(v) ? " · Siri" : "")
                + (traits.isEmpty ? "" : " · " + traits.joined(separator: ","))
            let detail = v.identifier
                + (english ? " · 评分 \(Self.score(v, lang: want))" : " · 非英语")
                + (novelty ? " · 已过滤" : "")
            return VoiceDiagnostic(id: v.identifier, title: title, detail: detail,
                                   english: english, excluded: novelty || !english)
        }
    }

    private func qualityText(_ q: AVSpeechSynthesisVoiceQuality) -> String {
        switch q {
        case .premium: return "高级"
        case .enhanced: return "增强"
        default: return "标准"
        }
    }

    // MARK: - 朗读

    /// 点整张卡就读。`key` 用于 UI 呼吸态；传 nil 表示试听。
    public func speak(_ text: String, key: String? = nil, lang: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let want = Self.normLang(lang ?? accent)
        guard let v = pick(want) else {
            lastWarning = "本机没有可用的英语语音，发音功能已降级"
            speakingKey = nil
            return
        }
        if Self.normLang(v.language) != want {
            lastWarning = "本机没有\(want == "en-gb" ? "英式" : "美式")音色，已用 \(Self.baseName(v)) 代替"
        }
        configureSession()

        token += 1
        let myToken = token
        // 原型里 cancel 后立刻 speak 会吞音，留 28ms 让合成器真正停下来
        synthesizer.stopSpeaking(at: .immediate)
        speakingKey = key
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.028) { [weak self] in
            guard let self, self.token == myToken else { return }
            let u = AVSpeechUtterance(string: trimmed)
            u.voice = v
            // Web Speech 的 1.0 = 常速；AVSpeechUtterance 的常速是 0.5，按比例映射
            u.rate = Float(clamp(self.rate, 0.5, 1.2) * Double(AVSpeechUtteranceDefaultSpeechRate))
            u.pitchMultiplier = 1.0
            u.volume = 1.0
            u.preUtteranceDelay = 0
            u.postUtteranceDelay = 0
            self.synthesizer.speak(u)
        }
    }

    public func stop() {
        token += 1
        synthesizer.stopSpeaking(at: .immediate)
        speakingKey = nil
    }

    /// 试听某个音色（设置页点 chip / 试听按钮）
    public func preview(_ identifier: String?) {
        let want = Self.normLang(accent)
        let v = identifier.flatMap { id in voices.first { $0.identifier == id } } ?? pick(want)
        guard let v else { return }
        configureSession()
        token += 1
        let myToken = token
        synthesizer.stopSpeaking(at: .immediate)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.028) { [weak self] in
            guard let self, self.token == myToken else { return }
            let u = AVSpeechUtterance(string: "beautiful")
            u.voice = v
            u.rate = Float(clamp(self.rate, 0.5, 1.2) * Double(AVSpeechUtteranceDefaultSpeechRate))
            u.pitchMultiplier = 1.0
            self.synthesizer.speak(u)
        }
    }

    private func configureSession() {
        guard !sessionConfigured else { return }
        sessionConfigured = true
        do {
            let s = AVAudioSession.sharedInstance()
            // .playback + .spokenAudio：静音键下仍然出声（发音是核心功能），
            // 并且来电/其他 App 说话时自动 duck，而不是被硬打断。
            try s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try s.setActive(true, options: [])
        } catch {
            lastWarning = "音频会话初始化失败：\(error.localizedDescription)"
        }
    }

    /// 打断（来电、Siri、切后台）后恢复。由 scenePhase 调用。
    public func handleInterruptionEnded() {
        do { try AVAudioSession.sharedInstance().setActive(true, options: []) } catch {}
    }

    public func deactivate() {
        stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        sessionConfigured = false
    }

    // MARK: - Delegate

    private final class Delegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        var onFinish: (@MainActor () -> Void)?
        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            Task { @MainActor in self.onFinish?() }
        }
        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            Task { @MainActor in self.onFinish?() }
        }
    }
}