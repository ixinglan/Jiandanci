import Foundation

/// 可复现的随机源。SplitMix64：实现短、分布好、跨平台逐位一致。
///
/// 之所以不用 `SystemRandomNumberGenerator`：出题与测试需要"同一个种子 → 同一局"，
/// 否则回归失败时无法复现，也没法和管线做对照。
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { self.state = seed }

    public mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// [0, 1) 双精度，取高 53 位，与 JS `Math.random()` 的值域语义一致。
    public mutating func unit() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    /// Fisher–Yates，与原型 `shuffle()` 的取整方式逐条一致。
    public mutating func shuffle<T>(_ array: [T]) -> [T] {
        var a = array
        guard a.count > 1 else { return a }
        var i = a.count - 1
        while i > 0 {
            let j = Int((unit() * Double(i + 1)).rounded(.down))
            a.swapAt(i, j)
            i -= 1
        }
        return a
    }
}