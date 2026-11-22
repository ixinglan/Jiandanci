import SwiftUI
import UIKit

/// 动态色：同一令牌在亮 / 暗两套外观下取不同值。
/// 视图层只认 `Palette.xxx`，不写 `colorScheme == .dark ? ... : ...`，
/// 这样两套主题不会分叉成两份 UI。
private func adaptive(_ light: UInt32, _ dark: UInt32,
                      lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
    Color(uiColor: UIColor { traits in
        let isDark = traits.userInterfaceStyle == .dark
        return UIColor(hexValue: isDark ? dark : light,
                       alpha: isDark ? darkAlpha : lightAlpha)
    })
}

/// 设计令牌。暗色沿用原型的深夜蓝，亮色改成暖纸底 + 白色面板，
/// 保持「英文卡是暖纸」这一品牌特征在两种外观下都成立。
public enum Palette {
    // 背景与容器：亮色是暖纸，暗色是深夜蓝
    public static let ink900 = adaptive(0xF4F1E8, 0x070B18)
    public static let ink800 = adaptive(0xFBF9F3, 0x0B1122)
    public static let ink700 = adaptive(0xFFFFFF, 0x111A33)
    public static let ink600 = adaptive(0xEFEADF, 0x182342)
    public static let ink500 = adaptive(0xE0DACB, 0x22305A)
    public static let ink400 = adaptive(0xC9C2B2, 0x33436F)

    public static let paper = adaptive(0xFBF7EC, 0xF6F1E4)
    public static let paper2 = adaptive(0xEFE6D4, 0xEBE3D2)
    public static let paperInk = Color(hex: 0x141C33)

    /// 彩色填充上的文字。亮色主题下填充色被压暗，用白字；暗色主题下填充色偏亮，用深字。
    public static let inkOnAccent = adaptive(0xFFFFFF, 0x0A1020)

    public static let blue = adaptive(0x3559D8, 0x4F7CFF)
    public static let violet = adaptive(0x6A3FE0, 0x8B5CFF)
    public static let lime = adaptive(0x4F8A12, 0xA8E85C)
    public static let coral = adaptive(0xD42C50, 0xFF5C7A)
    public static let amber = adaptive(0xA86A00, 0xFFB020)
    public static let teal = adaptive(0x00806F, 0x00C2A8)
    public static let orange = adaptive(0xCC5520, 0xFF7A45)

    public static let ok = lime
    public static let warn = amber
    public static let danger = coral
    public static let info = blue

    public static let txt = adaptive(0x17203A, 0xEDEFF7)
    public static let txt2 = adaptive(0x4B5670, 0xA8B2CE)
    public static let txt3 = adaptive(0x7C879D, 0x6C7899)

    public static let line = adaptive(0x17203A, 0x96AAE1, lightAlpha: 0.10, darkAlpha: 0.16)
    public static let line2 = adaptive(0x17203A, 0x96AAE1, lightAlpha: 0.18, darkAlpha: 0.28)

    /// 面板投影：亮色几乎不可见，暗色需要一层深影把卡片从背景里托起来。
    public static let panelShadow = adaptive(0x000000, 0x000000,
                                             lightAlpha: 0.06, darkAlpha: 0.42)

    public static let accent = blue

    /// 词书主色，来自 books.accent。亮色主题下整体压暗一成，
    /// 保证白字填充与彩色文字在浅底上都有足够对比度。
    public static func bookAccent(_ hex: String) -> Color {
        guard let rgb = rgbComponents(hex) else { return blue }
        return Color(uiColor: UIColor { traits in
            let f: CGFloat = traits.userInterfaceStyle == .dark ? 1 : 0.78
            return UIColor(red: rgb.0 * f, green: rgb.1 * f, blue: rgb.2 * f, alpha: 1)
        })
    }

    private static func rgbComponents(_ hex: String) -> (CGFloat, CGFloat, CGFloat)? {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (CGFloat((v >> 16) & 0xFF) / 255,
                CGFloat((v >> 8) & 0xFF) / 255,
                CGFloat(v & 0xFF) / 255)
    }
}

extension UIColor {
    /// 文件内使用：把 0xRRGGBB 转成 UIColor。
    fileprivate convenience init(hexValue: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hexValue >> 16) & 0xFF) / 255,
                  green: CGFloat((hexValue >> 8) & 0xFF) / 255,
                  blue: CGFloat(hexValue & 0xFF) / 255,
                  alpha: alpha)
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
            .shadow(color: Palette.panelShadow, radius: 9, x: 0, y: 3)
    }
}

extension View {
    public func glassPanel(radius: CGFloat = Metrics.panelRadius, tint: Color = Palette.ink700) -> some View {
        modifier(GlassPanel(radius: radius, tint: tint))
    }

    /// 主任务卡：比普通玻璃面板高一个层级——
    /// 更深的底色、更明显的描边与投影，首页只允许出现一张，形成视觉重心。
    public func heroPanel(accent: Color = Palette.accent) -> some View {
        modifier(HeroPanel(accent: accent))
    }
}

/// 首页主任务卡容器。顶部一道品牌色高光，是全 App 唯一的「强卡片」。
public struct HeroPanel: ViewModifier {
    var accent: Color
    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Palette.ink800)
            )
            .overlay(alignment: .top) {
                accent
                    .frame(height: 3)
                    .padding(.horizontal, 28)
                    .opacity(0.85)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Palette.line2, lineWidth: 1)
            )
            .shadow(color: Palette.panelShadow, radius: 18, x: 0, y: 8)
    }
}

extension AppSettings.Theme {
    /// 设置项 → SwiftUI 外观覆盖。nil 表示跟随系统。
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "亮色"
        case .dark: return "暗色"
        }
    }
}