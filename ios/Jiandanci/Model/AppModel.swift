import Foundation
import Observation

/// 全局唯一的状态源。轻量 MV：View 直接读它，Engine 是纯函数，Data 是 actor。
/// 不引入 ViewModel 层——七屏共享同一份学习状态，拆散只会带来同步问题。
@MainActor
@Observable
public final class AppModel {

    public enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: Phase = .loading
    public private(set) var lexicon = Lexicon.empty
    public private(set) var store: ProgressStore?
    public var progress = ProgressSnapshot()
    public private(set) var bootLog: [String] = []

    // MARK: 会话与界面状态（实现见 AppModel+Session.swift）

    /// `session` 的存储位。用下划线前缀是为了让扩展能定义带派生逻辑的访问器。
    var _session: LiveSession?
    public var lastResult: SessionResult?
    public var showMatch = false
    public var showResult = false
    public var roundFlash = false
    public var selectedTab: Screen = .home
    public var detailBook: String?
    public var detailWord: Word?
    public var toastMessage: Toast?

    public let speech = SpeechService()

    public struct Toast: Identifiable, Equatable {
        public let id = UUID()
        public let text: String
        public let kind: Kind
        public enum Kind { case ok, bad, info }
        public init(_ text: String, _ kind: Kind = .info) { self.text = text; self.kind = kind }
    }

    public func toast(_ text: String, _ kind: Toast.Kind = .info) {
        let t = Toast(text, kind)
        toastMessage = t
        // 唯一出口负责自动消失：调用方不用再关心计时，连点也只保留最新一条。
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            guard let self, self.toastMessage?.id == t.id else { return }
            self.toastMessage = nil
        }
    }

    /// 供测试注入：指定进度库目录，避免污染真机/模拟器数据。
    private let progressDirectory: URL?

    public init(progressDirectory: URL? = nil) {
        self.progressDirectory = progressDirectory
    }

    public var settings: AppSettings {
        get { progress.settings }
        set { progress.settings = newValue }
    }

    public var activeBook: Book? { lexicon.books.first { $0.id == progress.activeBook } }

    public func boot() async {
        guard phase == .loading else { return }
        bootLog = []
        do {
            let t0 = Date()
            lexicon = try await Lexicon.load()
            bootLog.append("词库加载 \(lexicon.totalWords) 词 / \(lexicon.books.count) 本，耗时 \(ms(t0))")

            let store = try ProgressStore(directory: progressDirectory)
            try await store.migrate()
            progress = try await store.snapshot()
            self.store = store
            bootLog.append("进度库就绪：\(store.fileURL.lastPathComponent)，卡片 \(progress.cards.count) 张")

            if lexicon.books.first(where: { $0.id == progress.activeBook }) == nil,
               let first = lexicon.books.first {
                progress.activeBook = first.id
            }
            phase = .ready
            bootLog.append("启动完成，总耗时 \(ms(t0))")
            syncSpeech()
        } catch {
            phase = .failed(String(describing: error))
            bootLog.append("启动失败：\(error)")
        }
    }

    private func ms(_ since: Date) -> String {
        String(format: "%.0f ms", Date().timeIntervalSince(since) * 1000)
    }

    /// 启动失败后的重试入口。词库缺失这类错误修好后不必杀进程。
    public func retryBoot() async {
        guard case .failed = phase else { return }
        phase = .loading
        await boot()
    }

    // MARK: - 持久化

    /// 所有写操作的唯一出口。失败不静默——记进 bootLog 供体检页展示。
    public func persist(_ write: ProgressStore.Write) async {
        guard let store else { return }
        do {
            try await store.commit(write)
        } catch {
            bootLog.append("写入失败：\(error)")
        }
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) async {
        var s = progress.settings
        mutate(&s)
        progress.settings = s
        syncSpeech()
        var w = ProgressStore.Write()
        w.settings = s
        await persist(w)
    }

    /// 设置 → 发音服务的单向同步。音色偏好按语言分别保存（美/英各记一个）。
    func syncSpeech() {
        let s = progress.settings
        speech.accent = s.accent
        speech.rate = s.rate
        speech.savedVoice = s.voice
        speech.ignoreSilentSwitch = s.ignoreSilentSwitch
        SoundFX.shared.enabled = s.sound
        SoundFX.shared.ignoreSilentSwitch = s.ignoreSilentSwitch
    }

    public func switchBook(_ id: String) async {
        guard lexicon.book(id) != nil, id != progress.activeBook else { return }
        progress.activeBook = id
        var w = ProgressStore.Write()
        w.activeBook = id
        await persist(w)
    }

    public func resetAll() async {
        guard let store else { return }
        // 与原型一致：清空学习痕迹，但保留用户的发音 / 计划设置。
        let keptSettings = progress.settings
        // 同时保留当前词书：ProgressSnapshot() 默认回到 cet4，
        // 不写回的话六级/托福用户重置后会被悄悄切回四级。
        let keptBook = progress.activeBook
        do {
            try await store.reset()
            progress = ProgressSnapshot()
            progress.settings = keptSettings
            progress.activeBook = keptBook
            session = nil
            lastResult = nil
            showMatch = false
            showResult = false
            detailWord = nil
            var w = ProgressStore.Write()
            w.settings = keptSettings
            w.activeBook = keptBook
            try await store.commit(w)
            bootLog.append("已清空全部学习记录")
        } catch {
            bootLog.append("重置失败：\(error)")
        }
    }

    // MARK: - 导出

    /// 导出学习记录到临时文件，交给系统分享面板。返回 nil 表示失败，原因已进 bootLog。
    public func exportProgress() async -> URL? {
        guard let store else { return nil }
        do {
            let data = try await store.exportJSON(lexiconTotal: lexicon.totalWords)
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "zh_CN")
            fmt.dateFormat = "yyyyMMdd-HHmm"
            let name = "简单词-学习记录-\(fmt.string(from: Date())).json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            bootLog.append("已导出学习记录：\(name)")
            return url
        } catch {
            bootLog.append("导出失败：\(error)")
            return nil
        }
    }
}