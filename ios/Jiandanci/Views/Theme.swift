import SwiftUI

/// 设计令牌。与原型 `:root` 的 CSS 变量一一对应，改一处两边同步。
/// 深色是主形态（Info.plist 里锁了 Dark），暖纸色只出现在英文卡上。
public enum Palette {
    public static let ink900 = Color(hex: 0x070B18)
    public static let ink800 = Color(hex: 0x0B1122)
    public static let ink700 = Color(hex: 0x111A33)
    public static let ink600 = Color(hex: 0x182342)
    public static let ink500 = Color(hex: 0x22305A)
    public static let ink400 = Color(hex: 0x33436F)

    public static let paper = Color(hex: 0xF6F1E4)
    public static let paper2 = Color(hex: 0xEBE3D2)
    public static let paperInk = Color(hex: 0x141C33)

    /// 彩色填充上的文字。恒定深色，不随主题反转——
    /// 否则亮色主题下 `ink900` 变成浅色，按钮上的字会直接消失。
    public static let inkOnAccent = Color(hex: 0x0A1020)

    public static let blue = Color(hex: 0x4F7CFF)
    public static let violet = Color(hex: 0x8B5CFF)
    public static let lime = Color(hex: 0xA8E85C)
    public static let coral = Color(hex: 0xFF5C7A)
    public static let amber = Color(hex: 0xFFB020)
    public static let teal = Color(hex: 0x00C2A8)
    public static let orange = Color(hex: 0xFF7A45)

    public static let ok = lime
    public static let warn = amber
    public static let danger = coral
    public static let info = blue

    public static let txt = Color(hex: 0xEDEFF7)
    public static let txt2 = Color(hex: 0xA8B2CE)
    public static let txt3 = Color(hex: 0x6C7899)

    public static let line = Color(hex: 0x96AAE1).opacity(0.16)
    public static let line2 = Color(hex: 0x96AAE1).opacity(0.28)

    public static let accent = blue

    /// 词书主色，来自 books.accent
    public static func bookAccent(_ hex: String) -> Color {
        Color(cssHex: hex) ?? blue
    }
}

extension Color {
    public init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }

    /// 解析 "#RRGGBB" / "RRGGBB"，失败返回 nil 而不是黑色——
    /// 词书配色来自数据，宁可回退到品牌蓝也不要一块死黑。
    public init?(cssHex: String) {
        var s = cssHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }
}

/// 字号走 Dynamic Type 的相对缩放，不写死 pt。
public enum Typo {
    public static let largeTitle = Font.system(.largeTitle, design: .rounded, weight: .bold)
    public static let title = Font.system(.title2, design: .rounded, weight: .bold)
    public static let headline = Font.system(.headline, design: .rounded, weight: .semibold)
    public static let body = Font.system(.body, design: .default)
    public static let callout = Font.system(.callout)
    public static let footnote = Font.system(.footnote)
    public static let caption = Font.system(.caption)
    public static let caption2 = Font.system(.caption2)
    /// 卡片上的英文单词
    public static let word = Font.system(.title3, design: .rounded, weight: .semibold)
    /// 卡片上的中文释义
    public static let sense = Font.system(.body, design: .default, weight: .medium)
    public static let phonetic = Font.system(.caption, design: .monospaced)
    /// 大数字（连胜、正确率）
    public static let metric = Font.system(.title, design: .rounded, weight: .heavy)
}

public enum Metrics {
    public static let gutter: CGFloat = 16
    public static let cardRadius: CGFloat = 16
    public static let panelRadius: CGFloat = 20
    public static let chipRadius: CGFloat = 12
    /// 卡片高度自适应区间，与原型 64–96px 对齐
    public static let cardMinHeight: CGFloat = 64
    public static let cardMaxHeight: CGFloat = 96
}

/// 深色玻璃面板：中文卡与内容容器的统一底。
public struct GlassPanel: ViewModifier {
    var radius: CGFloat = Metrics.panelRadius
    var tint: Color = Palette.ink700
    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tint.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.line, lineWidth: 1)
            )
    }
}

extension View {
    public func glassPanel(radius: CGFloat = Metrics.panelRadius, tint: Color = Palette.ink700) -> some View {
        modifier(GlassPanel(radius: radius, tint: tint))
    }
}