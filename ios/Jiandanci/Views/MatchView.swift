import SwiftUI

/// 配对局：左英文（暖纸卡）右中文（深色玻璃卡），两列独立洗牌。
/// 点左 → 点右判定；答对绿光后消隐，答错红光抖动后自动取消选择。
/// 不扣心心、不限次数——答错只断连击。
struct MatchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let s = model.session {
            GeometryReader { geo in
                let cardH = cardHeight(available: geo.size.height)
                // 网格高度固定，把剩余空间按 4:6 分给网格上/下——
                // 网格中心略低于屏幕中心，主要点击区落在拇指热区，而不是堆在顶部。
                let gridH = cardH * 5 + 4 * 8
                let slack = max(0, geo.size.height - gridH - MatchView.headerH - MatchView.footerH)
                let topPad = max(8, slack * 0.40)
                let bottomPad = max(8, slack * 0.60)
                // 宽屏（iPad / 横屏）上限 560pt，避免卡片被拉成横条。
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(spacing: 0) {
                        header(s)
                            .padding(.horizontal, Metrics.gutter)
                            .padding(.top, 10)
                            .padding(.bottom, 8)

                        Spacer(minLength: 0).frame(height: topPad)

                        HStack(alignment: .top, spacing: 10) {
                            column(s.leftOrder, side: .en, s: s, cardH: cardH)
                            column(s.rightOrder, side: .zh, s: s, cardH: cardH)
                        }
                        .padding(.horizontal, Metrics.gutter)
                        // 5 行卡片必须在固定高度内完整出现；字号上限收到无障碍 1 档，
                        // 其余页面仍完整跟随 Dynamic Type。
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)

                        Spacer(minLength: 0).frame(height: bottomPad)
                        footer(s)
                            .padding(.horizontal, Metrics.gutter)
                            .padding(.bottom, 10)
                    }
                    .frame(width: min(geo.size.width, 560), height: geo.size.height)
                    Spacer(minLength: 0)
                }
            }
            .background(Palette.ink900.ignoresSafeArea())
            .overlay { roundFlashOverlay }
            .statusBarHidden(false)
        } else {
            Palette.ink900.ignoresSafeArea()
        }
    }

    /// 头部/底部的估算高度，用于计算网格上下留白。
    static let headerH: CGFloat = 86
    static let footerH: CGFloat = 118

    /// 5 行卡片必须在 SE3 这类小屏上完整可见，不能靠滚动。
    /// reserved 含头/底与上下最小留白（各 8pt）。
    private func cardHeight(available: CGFloat) -> CGFloat {
        let reserved: CGFloat = Self.headerH + Self.footerH + 16
        let h = (available - reserved - 4 * 8) / 5
        return clamp(h, 52, Metrics.cardMaxHeight)
    }

    // MARK: 头部

    private func header(_ s: LiveSession) -> some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    Task { await model.backOrExit() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Palette.txt2)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Palette.ink600))
                }
                .pressable()
                .disabled(s.locked)
                .opacity(s.locked ? 0.45 : 1)
                .accessibilityLabel("退出本局")

                Spacer()
                Text("第 \(s.index + 1) / \(s.rounds.count) 局")
                    .font(Typo.headline.monospacedDigit())
                    .foregroundStyle(Palette.txt)
                Spacer()

                comboBadge(s)
            }
            HStack(spacing: 5) {
                ForEach(0..<s.rounds.count, id: \.self) { i in
                    Capsule()
                        .fill(i < s.index ? Palette.ok : (i == s.index ? Palette.accent : Palette.ink500))
                        .frame(height: 5)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("局进度")
            .accessibilityValue("第 \(s.index + 1) 局，共 \(s.rounds.count) 局")
        }
    }

    private func comboBadge(_ s: LiveSession) -> some View {
        let color: Color = s.combo >= 8 ? Palette.orange : (s.combo >= 4 ? Palette.amber : Palette.txt3)
        return HStack(spacing: 4) {
            Image(systemName: "flame.fill").font(.caption2)
            Text("\(s.combo)").font(Typo.headline.monospacedDigit())
        }
        .foregroundStyle(color)
        .frame(minWidth: 52, alignment: .trailing)
        .accessibilityLabel("连击 \(s.combo)")
    }

    // MARK: 两列

    private enum Side { case en, zh }

    private func column(_ words: [Word], side: Side, s: LiveSession, cardH: CGFloat) -> some View {
        // spacing 收为 0，间距改由每张卡顶部的 8pt padding 承担——
        // 这样卡片折叠坍缩为 0 高度时，间距也一起消失，不会留下一排 8pt 空洞。
        VStack(spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.element.id) { idx, w in
                card(w, side: side, s: s, height: cardH)
                    .padding(.top, idx == 0 ? 0 : 8)
                    .modifier(CollapseModifier(
                        collapsed: s.matched.contains(w.term),
                        reduceMotion: reduceMotion))
                    .accessibilityHidden(s.matched.contains(w.term))
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func card(_ w: Word, side: Side, s: LiveSession, height: CGFloat) -> some View {
        let matched = s.matched.contains(w.term)
        let selected = side == .en ? s.selEn == w.term : s.selZh == w.term
        let good = side == .en ? s.goodPair?.en == w.term : s.goodPair?.zh == w.term
        let bad = side == .en ? s.badPair?.en == w.term : s.badPair?.zh == w.term
        let speaking = model.speech.speakingKey == w.key && side == .en

        Button {
            Task {
                if side == .en { await model.pickEn(w.term) } else { await model.pickZh(w.term) }
            }
        } label: {
            ZStack {
                if side == .en {
                    englishFace(w, matched: matched, selected: selected,
                                good: good, bad: bad, speaking: speaking, kind: s.kinds[w.term])
                } else {
                    chineseFace(w, matched: matched, selected: selected, good: good, bad: bad)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
        }
        .buttonStyle(.plain)
        .disabled(matched || s.locked)
        .modifier(Shake(active: bad && !reduceMotion))
        .scaleEffect(good && !reduceMotion ? 1.03 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.6), value: good)
        .accessibilityLabel(side == .en ? "英文 \(w.term)" : "中文 \(w.sense)")
        .accessibilityHint(side == .en ? "点一下朗读并选中，再点右侧对应释义" : "点一下选择这个释义")
        .accessibilityAddTraits(matched ? .isStaticText : .isButton)
        .accessibilityValue(matched ? "已配对" : (selected ? "已选中" : ""))
    }

    private func englishFace(_ w: Word, matched: Bool, selected: Bool, good: Bool,
                             bad: Bool, speaking: Bool, kind: WordKind?) -> some View {
        let ring: Color = bad ? Palette.danger : (good ? Palette.ok : (selected ? Palette.accent : .clear))
        return VStack(spacing: 2) {
            HStack(spacing: 4) {
                if kind == .rev {
                    Text("复习")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.teal)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(Capsule().fill(Palette.teal.opacity(0.16)))
                }
                Spacer(minLength: 0)
                Image(systemName: speaking ? "speaker.wave.2.fill" : "speaker.wave.2")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(speaking ? Palette.blue : Palette.paperInk.opacity(0.4))
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: speaking)
            }
            Text(w.term)
                .font(Typo.word)
                .foregroundStyle(Palette.paperInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(w.phoneticDisplay)
                .font(Typo.phonetic)
                .foregroundStyle(Palette.paperInk.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .fill(matched
                      ? AnyShapeStyle(Palette.ink500.opacity(0.45))
                      : AnyShapeStyle(LinearGradient(colors: [Palette.paper, Palette.paper2],
                                                     startPoint: .top, endPoint: .bottom)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(selected || good || bad ? ring : Palette.paperInk.opacity(0.10),
                              lineWidth: selected || good || bad ? 3 : 1)
        )
        .shadow(color: Palette.panelShadow, radius: 4, y: 1)
        .overlay {
            if matched {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3).foregroundStyle(Palette.ok.opacity(0.75))
            }
        }
        .opacity(matched ? 0.4 : 1)
    }

    private func chineseFace(_ w: Word, matched: Bool, selected: Bool,
                             good: Bool, bad: Bool) -> some View {
        let ring: Color = bad ? Palette.danger : (good ? Palette.ok : (selected ? Palette.accent : Palette.line))
        let tint: Color = bad ? Palette.danger.opacity(0.2)
            : (good ? Palette.ok.opacity(0.18)
               : (selected ? Palette.accent.opacity(0.2) : Palette.ink700.opacity(0.92)))
        return Text(w.sense)
            .font(Typo.sense)
            .foregroundStyle(matched ? Palette.txt3 : Palette.txt)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(tint)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(ring, lineWidth: selected || good || bad ? 3 : 1)
            )
            .overlay {
                if matched {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3).foregroundStyle(Palette.ok.opacity(0.7))
                }
            }
            .opacity(matched ? 0.35 : 1)
    }

    // MARK: 底部

    private func footer(_ s: LiveSession) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                Label("\(s.ok)/\(s.all)", systemImage: "checkmark.circle")
                    .font(Typo.caption.monospacedDigit())
                    .foregroundStyle(Palette.txt2)
                Label("最佳连击 \(s.best)", systemImage: "flame")
                    .font(Typo.caption.monospacedDigit())
                    .foregroundStyle(Palette.txt3)
                Spacer()
                if s.free { Chip("自由复习", color: Palette.teal) }
            }
            HStack(spacing: 10) {
                Button {
                    Task { await model.skipRound() }
                } label: {
                    Text("跳过本局")
                        .font(Typo.footnote.weight(.semibold))
                        .foregroundStyle(Palette.txt2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Palette.ink600))
                }
                .pressable()
                .disabled(s.locked)
                .opacity(s.locked ? 0.45 : 1)
                Button {
                    Task { await model.exitSession() }
                } label: {
                    Text("结束")
                        .font(Typo.footnote.weight(.semibold))
                        .foregroundStyle(Palette.txt2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Palette.ink600))
                }
                .pressable()
                .disabled(s.locked)
                .opacity(s.locked ? 0.45 : 1)
            }
        }
    }

    @ViewBuilder
    private var roundFlashOverlay: some View {
        if model.roundFlash {
            ZStack {
                // 棋盘在本局完成时已折叠清空，用半透明深色底承接，避免露出空白网格。
                Palette.ink900.opacity(0.55).ignoresSafeArea()
                Palette.ok.opacity(0.1).ignoresSafeArea()
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 46)).foregroundStyle(Palette.ok)
                    Text("本局完成").font(Typo.title).foregroundStyle(Palette.txt)
                }
                .padding(28)
                .glassPanel(tint: Palette.ink700)
            }
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }
}

/// 配对成功后的「折叠让位」（设计文档 §3.4 / §4.2）：
/// 卡片缩退淡出，同时布局高度坍缩为 0，下方卡片平滑上移补位——
/// 而不是只淡化到 0.4 透明度后继续占位、让视线反复跳过废卡。
struct CollapseModifier: ViewModifier {
    let collapsed: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(collapsed ? 0 : 1)
            .scaleEffect(collapsed && !reduceMotion ? 0.7 : 1)
            // nil = 展开时不约束高度，保持原有卡片高度；坍缩时布局占位归零。
            .frame(height: collapsed ? 0 : nil)
            .clipped()
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: collapsed)
    }
}

/// 答错抖动。用 keyframe 而不是 repeatForever，避免残留动画。
/// 关键帧轨道保持无条件构建，只在渲染时判断 active——
/// 把 `if active` 放进 keyframes 构建器会触发 Swift 编译器诊断崩溃。
struct Shake: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Double(0), trigger: active) { view, x in
            view.offset(x: active ? CGFloat(x) : 0)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-7.0, duration: 0.06)
                CubicKeyframe(6.0, duration: 0.06)
                CubicKeyframe(-4.0, duration: 0.06)
                CubicKeyframe(3.0, duration: 0.06)
                CubicKeyframe(0.0, duration: 0.06)
            }
        }
    }
}