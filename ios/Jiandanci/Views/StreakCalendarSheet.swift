import SwiftUI

/// 连胜徽章点开后的月度打卡日历。
/// 数据全部来自本地 `daily` 统计：有学习记录的日子点亮，颜色越深当天学得越多；
/// 历史月份里空白的格子就是断开的日子。
struct StreakCalendarSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// 当前查看的月份（年份 + 月份，1...12）
    @State private var year: Int = Calendar.current.component(.year, from: Date())
    @State private var month: Int = Calendar.current.component(.month, from: Date())
    @State private var selectedKey: String?

    private let cal = Calendar.current
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            summary
            monthNav
            grid
            legend
            dayDetail
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ink900.ignoresSafeArea())
        .onAppear {
            if selectedKey == nil { selectedKey = dayKey() }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("打卡日历").font(Typo.title).foregroundStyle(Palette.txt)
                Text("有学习记录的日子会点亮，空白就是当天没学")
                    .font(Typo.caption).foregroundStyle(Palette.txt3)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.txt2)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Palette.ink600))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            miniStat("\(model.progress.streak.count)", "当前连续", unit: "天", color: Palette.orange)
            miniStat("\(model.progress.streak.best)", "最长连续", unit: "天", color: Palette.accent)
            miniStat("\(monthActiveCount)", "本月打卡", unit: "天", color: Palette.ok)
        }
    }

    private func miniStat(_ value: String, _ label: String, unit: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(color).monospacedDigit()
                Text(unit).font(Typo.caption2.weight(.semibold)).foregroundStyle(Palette.txt3)
            }
            Text(label).font(Typo.caption).foregroundStyle(Palette.txt3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassPanel(radius: Metrics.cardRadius, tint: Palette.ink700)
    }

    // MARK: - 月份切换

    private var monthNav: some View {
        HStack {
            Button {
                shiftMonth(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(canGoPrev ? Palette.txt : Palette.txt3.opacity(0.4))
                    .frame(width: 38, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(!canGoPrev)
            Spacer()
            Text("\(year) 年 \(month) 月")
                .font(Typo.headline.monospacedDigit())
                .foregroundStyle(Palette.txt)
            Spacer()
            Button {
                shiftMonth(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(canGoNext ? Palette.txt : Palette.txt3.opacity(0.4))
                    .frame(width: 38, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(!canGoNext)
        }
    }

    // MARK: - 日历网格（周一起排）

    private var grid: some View {
        let cells = makeCells()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(weekdays, id: \.self) { d in
                    Text(d)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.txt3)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7),
                      spacing: 6) {
                ForEach(cells) { cell in
                    dayCell(cell)
                }
            }
        }
    }

    private struct DayCell: Identifiable {
        let id: String
        let key: String?
        let day: Int
        let isFuture: Bool
        let isToday: Bool
        let count: Int
    }

    private func makeCells() -> [DayCell] {
        guard let monthStart = cal.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = cal.range(of: .day, in: .month, for: monthStart) else { return [] }
        let lead = (cal.component(.weekday, from: monthStart) + 5) % 7
        var out: [DayCell] = []
        for i in 0..<lead { out.append(DayCell(id: "lead-\(i)", key: nil, day: 0, isFuture: true, isToday: false, count: 0)) }
        let todayKey = dayKey()
        for day in range {
            guard let date = cal.date(from: DateComponents(year: year, month: month, day: day)) else { continue }
            let key = dayKey(date)
            let stat = model.progress.daily[key]
            out.append(DayCell(id: key, key: key, day: day,
                               isFuture: key > todayKey,
                               isToday: key == todayKey,
                               count: stat.map { $0.newCount + $0.reviewCount } ?? 0))
        }
        return out
    }

    private func dayCell(_ cell: DayCell) -> some View {
        let level = intensity(cell.count)
        let selected = cell.key != nil && cell.key == selectedKey
        return Button {
            guard let key = cell.key, !cell.isFuture else { return }
            selectedKey = key
        } label: {
            ZStack {
                if cell.day == 0 {
                    Color.clear
                } else if cell.count > 0 {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Palette.accent.opacity(0.25 + 0.22 * Double(level)))
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Palette.ink600.opacity(cell.isFuture ? 0.35 : 0.7))
                }
                if cell.day > 0 {
                    Text("\(cell.day)")
                        .font(.system(size: 12, weight: cell.isToday ? .bold : .medium)
                            .monospacedDigit())
                        .foregroundStyle(cell.count > 0 ? Palette.txt : Palette.txt3)
                }
            }
            .frame(height: 40)
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(cell.isToday ? Palette.orange : (selected ? Palette.accent : .clear),
                                  lineWidth: cell.isToday ? 2 : 1.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(cell.day == 0 || cell.isFuture)
        .accessibilityLabel(cell.day == 0 ? "" : "\(month)月\(cell.day)日，\(cell.count > 0 ? "学习 \(cell.count) 词" : "未学习")")
    }

    /// 0 未学 / 1...4 四档浓度。
    private func intensity(_ count: Int) -> Int {
        switch count {
        case 1...5: return 1
        case 6...15: return 2
        case 16...30: return 3
        default: return count > 30 ? 4 : 0
        }
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text("少").font(Typo.caption2).foregroundStyle(Palette.txt3)
            ForEach(1..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Palette.accent.opacity(0.25 + 0.22 * Double(i)))
                    .frame(width: 16, height: 12)
            }
            Text("多").font(Typo.caption2).foregroundStyle(Palette.txt3)
            Spacer()
            Circle().strokeBorder(Palette.orange, lineWidth: 2)
                .frame(width: 11, height: 11)
            Text("今天").font(Typo.caption2).foregroundStyle(Palette.txt3)
        }
    }

    // MARK: - 选中日详情

    @ViewBuilder
    private var dayDetail: some View {
        if let key = selectedKey, let stat = model.progress.daily[key] {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.ok)
                Text("\(formatKey(key))：学了 \(stat.newCount + stat.reviewCount) 词（新词 \(stat.newCount) · 复习 \(stat.reviewCount)），完成 \(stat.rounds) 局")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.txt2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPanel(radius: Metrics.cardRadius, tint: Palette.ink700)
        } else if let key = selectedKey {
            HStack(spacing: 10) {
                Image(systemName: "circle.dashed")
                    .foregroundStyle(Palette.txt3)
                Text("\(formatKey(key))：当天没有学习记录，连胜会从这里断开。")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.txt3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPanel(radius: Metrics.cardRadius, tint: Palette.ink700)
        }
    }

    // MARK: - 派生

    private var monthActiveCount: Int {
        model.progress.daily.keys.filter { $0.hasPrefix(String(format: "%04d-%02d", year, month)) }.count
    }

    /// 最早有记录的月份，没有记录则只能看当月。
    private var earliestMonth: (year: Int, month: Int) {
        guard let first = model.progress.daily.keys.min(),
              let y = Int(first.prefix(4)),
              let m = Int(first.dropFirst(5).prefix(2)) else {
            let now = Calendar.current.dateComponents([.year, .month], from: Date())
            return (now.year ?? year, now.month ?? month)
        }
        return (y, m)
    }

    private var canGoPrev: Bool {
        (year, month) != (earliestMonth.year, earliestMonth.month)
    }

    private var canGoNext: Bool {
        let now = Calendar.current.dateComponents([.year, .month], from: Date())
        return year < (now.year ?? year)
            || (year == (now.year ?? year) && month < (now.month ?? month))
    }

    private func shiftMonth(_ delta: Int) {
        let comps = DateComponents(year: year, month: month + delta)
        guard let date = cal.date(from: comps) else { return }
        let c = cal.dateComponents([.year, .month], from: date)
        year = c.year ?? year
        month = c.month ?? month
    }

    private func formatKey(_ key: String) -> String {
        let parts = key.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) else { return key }
        return "\(m) 月 \(d) 日"
    }
}
