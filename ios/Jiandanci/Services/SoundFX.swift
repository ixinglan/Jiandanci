import AVFoundation
import Foundation

/// 交互音效：与原型 `Audio2` 逐音对齐（同频率、同时长、同包络）。
///
/// 全部在内存里合成 PCM，**零音频资源文件**——包体不会因为几个提示音变大，
/// 也不存在资源丢失导致静音的风险。波形/包络参数直接照搬 WebAudio 版：
/// 12ms 线性起音 → 指数衰减到 0.0008，滑音用指数频率斜坡。
@MainActor
public final class SoundFX {

    public static let shared = SoundFX()

    /// 对应设置里的「音效」开关。关掉后所有方法立即返回。
    public var enabled = true

    /// 与 SpeechService 同一口径：false 尊重静音键（.ambient），true 静音键下仍出声（.playback）。
    public var ignoreSilentSwitch = false {
        didSet {
            guard oldValue != ignoreSilentSwitch else { return }
            // 下次播放走 ensureRunning 时按新类别重配 AVAudioSession。
            running = false
        }
    }

    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private var running = false
    private var cache: [String: AVAudioPCMBuffer] = [:]

    private init() {
        // 4 个播放器轮转：tap 与 good 常常同一帧触发，单节点会把它们排成队，
        // 听起来就是「答对之后半秒才响」。
        for _ in 0..<4 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        engine.mainMixerNode.outputVolume = 0.9
        NotificationCenter.default.addObserver(
            self, selector: #selector(configChanged),
            name: .AVAudioEngineConfigurationChange, object: engine)
    }

    @objc private nonisolated func configChanged() {
        Task { @MainActor in
            running = false
            try? engine.start()
            running = engine.isRunning
            for p in players { p.play() }
        }
    }

    // MARK: - 对外音色

    public func tap() { play("tap", [Tone(720, 0.06, .triangle, 0.09)]) }

    public func good(_ combo: Int) {
        let base = 523.25 * pow(2, Double(min(combo, 7)) / 24)
        play("good\(min(combo, 7))", [Tone(base, 0.13, .sine, 0.13),
                                     Tone(base * 1.5, 0.2, .sine, 0.09, delay: 0.06)])
    }

    public func bad() {
        play("bad", [Tone(196, 0.22, .sawtooth, 0.08, slideTo: 110),
                     Tone(146, 0.26, .triangle, 0.06, delay: 0.03)])
    }

    public func combo(_ n: Int) {
        play("combo", [0, 4, 7, 12].enumerated().map { i, s in
            Tone(523.25 * pow(2, Double(s) / 12), 0.16, .sine, 0.08, delay: Double(i) * 0.05)
        })
    }

    public func round() {
        play("round", [523.25, 659.25, 783.99, 1046.5].enumerated().map { i, f in
            Tone(f, 0.34, .sine, 0.09, delay: Double(i) * 0.07)
        })
    }

    public func finish() {
        play("finish", [392, 523.25, 659.25, 783.99, 1046.5].enumerated().map { i, f in
            Tone(f, 0.5, .triangle, 0.08, delay: Double(i) * 0.09)
        })
    }

    public func streak() {
        play("streak", [Tone(880, 0.3, .sine, 0.1), Tone(1174, 0.4, .sine, 0.07, delay: 0.1)])
    }

    /// 设置页试听音效开关时用。
    public func preview() { good(3) }

    // MARK: - 合成与播放

    private struct Tone {
        enum Wave { case sine, triangle, sawtooth }
        let freq: Double
        let dur: Double
        let wave: Wave
        let gain: Double
        let delay: Double
        let slideTo: Double?
        init(_ freq: Double, _ dur: Double, _ wave: Wave, _ gain: Double,
             delay: Double = 0, slideTo: Double? = nil) {
            self.freq = freq; self.dur = dur; self.wave = wave
            self.gain = gain; self.delay = delay; self.slideTo = slideTo
        }
    }

    private func play(_ key: String, _ tones: [Tone]) {
        guard enabled, !tones.isEmpty else { return }
        guard let buf = cache[key] ?? render(key: key, tones: tones) else { return }
        guard ensureRunning() else { return }
        let p = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        p.scheduleBuffer(buf, at: nil, options: .interrupts)
        if !p.isPlaying { p.play() }
    }

    private func ensureRunning() -> Bool {
        if running && engine.isRunning { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            // 与 SpeechService 同一套会话参数：
            // 开「静音键下仍发音」用 .playback（来电自动压低），否则 .ambient 尊重静音键。
            if ignoreSilentSwitch {
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            } else {
                try session.setCategory(.ambient, mode: .spokenAudio)
            }
            try session.setActive(true)
            try engine.start()
            for p in players where !p.isPlaying { p.play() }
            running = true
            return true
        } catch {
            running = false
            return false
        }
    }

    private func render(key: String, tones: [Tone]) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        let total = (tones.map { $0.delay + $0.dur + 0.02 }.max() ?? 0)
        let frames = AVAudioFrameCount(max(1, Int(total * sr)))
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let out = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frames
        for i in 0..<Int(frames) { out[i] = 0 }

        for tone in tones {
            let start = Int(tone.delay * sr)
            let count = Int(tone.dur * sr)
            let attack = max(1, Int(0.012 * sr))
            let ratio = tone.slideTo.map { max(30, $0) / tone.freq } ?? 1
            var phase = 0.0
            for k in 0..<count {
                let idx = start + k
                guard idx < Int(frames) else { break }
                let t = Double(k) / sr
                // 指数频率斜坡：f(t) = f0 · ratio^(t/dur)，相位必须积分而不是直接乘 t
                let f = tone.freq * pow(ratio, t / tone.dur)
                phase += 2 * Double.pi * f / sr
                if phase > 2 * Double.pi { phase -= 2 * Double.pi }
                let x = phase / (2 * Double.pi)
                let sample: Double
                switch tone.wave {
                case .sine: sample = sin(phase)
                case .triangle: sample = 4 * abs(x - 0.5) - 1
                case .sawtooth: sample = 2 * x - 1
                }
                let env: Double
                if k < attack {
                    env = tone.gain * Double(k) / Double(attack)
                } else {
                    let p = Double(k - attack) / Double(max(1, count - attack))
                    env = tone.gain * pow(0.0008 / tone.gain, p)
                }
                out[idx] += Float(sample * env)
            }
        }
        // 混音后可能超过 ±1，软削顶避免爆音
        for i in 0..<Int(frames) { out[i] = tanh(out[i]) }
        cache[key] = buf
        return buf
    }
}