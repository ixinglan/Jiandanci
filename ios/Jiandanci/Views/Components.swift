import SwiftUI

// MARK: - 小组件

/// 编辑式分组标签：小号、加宽字距，用来给卡片/区块定调，
/// 比直接放一个大标题更有层级，也让用户先读懂「这一块是什么」。
public struct Eyebrow: View {
    let text: String
    var color: Color = Palette.txt3
    public init(_ text: String, color: Color = Palette.txt3) {
        self.text = text; self.color = color
    }
    public var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .tracking(1.6)
            .textCase(.uppercase)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

public struct Chip: View {
    let text: String
    var color: Color = Palette.txt2
    var filled = false
    public init(_ text: String, color: Color = Palette.txt2, filled: Bool = false) {
        self.text = text; self.color = color; self.filled = filled
    }
    public var body: some View {
        Text(text)
            .font(Typo.caption.weight(.semibold))
            .foregroundStyle(filled ? Palette.inkOnAccent : color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(filled ? color : color.opacity(0.14))
            )
            .overlay(Capsule().strokeBorder(color.opacity(filled ? 0 : 0.3), lineWidth: 1))
    }
}

/// 统计块。数字 + 完整含义标签（必填，不允许出现看不懂的裸数字），
/// 可选 SF Symbol 图标与数字单位后缀。
public struct StatTile: View {
    let value: String
    let label: String
    var unit: String?
    var icon: String?
    var color: Color = Palette.txt
    public init(_ value: String, _ label: String, color: Color = Palette.txt,
                icon: String? = nil, unit: String? = nil) {
        self.value = value; self.label = label; self.color = color
        self.icon = icon; self.unit = unit
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(Typo.metric).foregroundStyle(color)
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.55)
                if let unit {
                    Text(unit).font(Typo.caption.weight(.semibold))
                        .foregroundStyle(Palette.txt3)
                }
            }
            Text(label).font(Typo.caption).foregroundStyle(Palette.txt3)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .glassPanel(radius: Metrics.cardRadius, tint: Palette.ink700)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value)\(unit ?? "")")
    }
}

/// 自动换行的芯片容器。音色数量不固定，横向滚动会把后面的角色藏起来，
/// 用 Layout 协议做朴素的流式排布即可。
public struct FlexChips: Layout {
    var spacing: CGFloat = 8
    public init(spacing: CGFloat = 8) { self.spacing = spacing }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews,
                             cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0, rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
        }
        return CGSize(width: maxWidth == .infinity ? rowWidth : maxWidth,
                      height: totalHeight + rowHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                              subviews: Subviews, cache: inout Void) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

public struct ProgressBar: View {
    let value: Double
    var color: Color = Palette.accent
    var height: CGFloat = 8
    public init(_ value: Double, color: Color = Palette.accent, height: CGFloat = 8) {
        self.value = clamp(value, 0, 1); self.color = color; self.height = height
    }
    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.ink500.opacity(0.6))
                Capsule()
                    .fill(LinearGradient(colors: [color, color.opacity(0.55)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geo.size.width * value))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("进度")
        .accessibilityValue("\(Int(value * 100))%")
    }
}

/// 今日完成度圆环。周长 2πr 与原型 SVG 的 257.6 一致（r=41）。
public struct ProgressRing: View {
    let value: Double
    var color: Color = Palette.accent
    var lineWidth: CGFloat = 9
    public init(_ value: Double, color: Color = Palette.accent, lineWidth: CGFloat = 9) {
        self.value = clamp(value, 0, 1); self.color = color; self.lineWidth = lineWidth
    }
    public var body: some View {
        ZStack {
            Circle().stroke(Palette.ink500.opacity(0.7), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: value)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.5), value: value)
            Text("\(Int(value * 100))%")
                .font(Typo.headline.monospacedDigit())
                .foregroundStyle(Palette.txt)
        }
        .accessibilityElement()
        .accessibilityLabel("今日完成度")
        .accessibilityValue("\(Int(value * 100))%")
    }
}

public struct SectionTitle: View {
    let text: String
    var trailing: String?
    public init(_ text: String, trailing: String? = nil) {
        self.text = text; self.trailing = trailing
    }
    public var body: some View {
        HStack {
            Text(text).font(Typo.headline).foregroundStyle(Palette.txt)
            Spacer()
            if let trailing {
                Text(trailing).font(Typo.caption).foregroundStyle(Palette.txt3)
            }
        }
    }
}

public struct EmptyState: View {
    let icon: String
    let title: String
    let detail: String
    public init(icon: String, title: String, detail: String) {
        self.icon = icon; self.title = title; self.detail = detail
    }
    public var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Palette.txt3)
            Text(title).font(Typo.headline).foregroundStyle(Palette.txt2)
            Text(detail).font(Typo.footnote).foregroundStyle(Palette.txt3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, Metrics.gutter)
    }
}

public struct PrimaryButton: View {
    let title: String
    var subtitle: String?
    var color: Color = Palette.accent
    var enabled = true
    let action: () -> Void
    public init(_ title: String, subtitle: String? = nil, color: Color = Palette.accent,
                enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title; self.subtitle = subtitle; self.color = color
        self.enabled = enabled; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title).font(Typo.headline)
                if let subtitle {
                    Text(subtitle).font(Typo.caption).opacity(0.82)
                }
            }
            .foregroundStyle(Palette.inkOnAccent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, subtitle == nil ? 15 : 12)
            .background(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .fill(enabled ? color : Palette.ink400)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle ?? "")
    }
}

public struct ToastView: View {
    let toast: AppModel.Toast
    public var body: some View {
        let color: Color = {
            switch toast.kind {
            case .ok: return Palette.ok
            case .bad: return Palette.danger
            case .info: return Palette.info
            }
        }()
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(toast.text).font(Typo.footnote.weight(.medium)).foregroundStyle(Palette.txt)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Capsule().fill(Palette.ink600.opacity(0.97)))
        .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 1))
        .shadow(color: Palette.panelShadow, radius: 14, y: 6)
        .accessibilityElement(children: .combine)
    }
}

/// 统一的页面骨架：深色底 + 顶部安全区 + 可滚动内容。
public struct ScreenScaffold<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content
    public init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.subtitle = subtitle; self.content = content()
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Typo.largeTitle).foregroundStyle(Palette.txt)
                    if let subtitle {
                        Text(subtitle).font(Typo.footnote).foregroundStyle(Palette.txt3)
                    }
                }
                content
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .frame(maxWidth: 660, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Palette.ink900.ignoresSafeArea())
    }
}

extension View {
    /// 轻触反馈 + 按压缩放，全局按钮统一手感。
    public func pressable() -> some View {
        buttonStyle(PressableStyle())
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

func formatDuration(_ ms: Millis) -> String {
    let s = Int(ms / 1000)
    if s < 60 { return "\(s) 秒" }
    return "\(s / 60) 分 \(s % 60) 秒"
}

func greeting(for date: Date = Date()) -> String {
    let h = Calendar.current.component(.hour, from: date)
    if h < 6 { return "夜深了" }
    if h < 11 { return "早上好" }
    if h < 14 { return "中午好" }
    if h < 18 { return "下午好" }
    return "晚上好"
}