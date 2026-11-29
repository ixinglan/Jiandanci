# 简单词 iOS App · 设计与功能审查报告

> 审查日期：2026-11-24 · 范围：`ios/Jiandanci` 全部 Swift 源码
> 结论：**工程质量相当高**——分层清晰（Engine 纯函数 / Data actor / View 薄壳）、FSRS 与出题器有逐条对照原型的注释与单测、零第三方依赖、亮暗双主题用语义色而非双份 UI。真正的问题集中在**几个"数字口径"和"交互语义"的细节**上，不是架构问题。下面按严重度排列。

---

## 一、功能 Bug

### 🔴 B1（高）今日完成度圆环与"目标/已完成"文案算错
`Views/HomeView.swift:23-25`

```swift
let rv  = min(ctx.remainingReview, due.count)   // 这是"今天还剩多少复习"，会越做越小
let goal = model.progress.settings.dailyNew + rv // ← 把"剩余"当成了"目标"
let done = t.newCount + t.reviewCount            // 这是"累计已完成"，只增不减
```

`goal` 用的是**剩余复习量**（随复习推进不断变小），`done` 是**累计值**（只增不减），两者不是同一个口径。实际效果：早上目标 = 10 新词 + 40 复习 = 50，做完 20 个复习后"目标"掉到 30，全部做完后出现「目标 10 词 · 已完成 50 词」这种自相矛盾的文案，圆环百分比也跟着失真（先慢后跳、最后硬顶到 100%）。

**应改为**：`goal = dailyNew + min(dailyReview, 今日到期总数)`，即一天内**固定**的目标值，`done/goal` 才是真实的完成度。当前 `due.count`（HomeView 第 15 行）已经是"今日全部到期"，取 `min(dailyReview, due.count)` 即可。

### 🟠 B2（中高）先点中文再点英文 → 反应时≈0，一律判"秒答(Easy)"
`Model/AppModel+Session.swift:138 / 175`

`firstLook` 只在 `pickEn`（点英文卡）时记录。配对判定 `attempt()` 里：

```swift
let elapsed = now - (s.firstLook[key] ?? now)   // 先点中文时 ≈ 0
let rating = Rating.derive(wrongCount: wrongs, elapsed: elapsed)  // <3000 → .easy
```

用户**先点右侧中文、再点左侧英文**（完全合法的操作顺序）时，`elapsed ≈ 0`，这个词被判为「秒答」，FSRS 首次间隔直接给到 3 天。这会把"先读中文再配对"的词系统性高估，复习间隔被错误拉长——恰恰是 SRS 最怕的"假掌握"。

**建议**：`firstLook` 改为「本局发牌时」或「该词第一次被任一侧点中时」记录，而不是只在点英文时记录。

### 🟠 B3（中）结算页/生词本"点一下即发音"，实际会弹详情弹层
`Views/ResultView.swift:101-104`、`Views/ProgressView.swift:172-175`

```swift
Button {
    model.speakWord(w)     // 发音
    model.detailWord = w   // 同时打开词卡详情 sheet
}
```

结果页顶部明明写着"点一行即发音"，但点一下既朗读、又弹出整页详情 sheet，用户只想听个发音却被弹层打断。**两个动作的语义互相污染**。

**建议**：把"发音"和"打开详情"拆开——点文字/喇叭图标 = 发音，点行尾的展开图标（或长按）= 打开详情。

### 🟠 B4（中）答对/答错动画锁定期，X、结束、跳过按钮未禁用
`Views/MatchView.swift:74-83 / 266-290` vs `AppModel+Session.swift:172-221`

答对后 `s.locked = true` 持续 330ms（答错 440ms），卡片按钮用 `.disabled(matched || s.locked)` 锁住了，但头部 X、底部「结束」「跳过本局」没有 `disabled(s.locked)`。这 330ms 内点 X，会走 `exitSession` 把刚配对完的这局记成「这一轮先存下来了」（partial），而不是「本局完成」——用户明明答对了，却看到"提前退出"的结果页。低概率但可复现。

**建议**：锁定期内同时禁用退出/跳过按钮，或把退出改为"先记录为完整局"。

### 🟡 B5（低）重置学习进度会把当前词书打回「四级」
`Model/AppModel.swift:147-168`

`resetAll()` 里 `progress = ProgressSnapshot()` 会把 `activeBook` 回到默认 `"cet4"`，再写回库。产品承诺"保留设置"，但用户如果在六级/托福书，重置后会被切回四级。

**建议**：重置前先保存 `progress.activeBook`，重置后原样写回（或明确告知"会回到第一本词书"）。

---

## 二、设计与体验问题

### 🟠 D1 配对成功不"折叠让位"，丢了核心爽感
`Views/MatchView.swift:198-217`

设计文档 §3.4、§4.2 明确要求"配对成功 = 两张卡立即淡出并**让位**""立即折叠 + 平滑补位"，还专门点名多邻国被吐槽的"消除位置刷新延迟"。当前实现只是把卡片淡到 0.4 透明度 + 打勾 + 禁点，**卡片仍占位不动**。结果是：5 对网格里已配对的卡一直留在原地，连续配对时视线要反复跳过淡出的卡——正是文档要避免的缺陷，同时"消失"这个爽感来源也没了。

（若保留占位是刻意的对齐策略，建议至少加一个"已消除"的坍缩/收缩动画，而不是纯透明度。）

### 🟠 D2 静音键行为与原始需求冲突，且没有"忽略静音"开关
`Services/SpeechService.swift:372-384`、`Services/SoundFX.swift:115-130`

两处都用 `.playback` + `.spokenAudio`，注释还明确写"静音键下仍然出声"。但 v1 规划 §4.3 白纸黑字要求"**默认尊重静音键（学生场景刚需）**，并在设置里留'忽略静音'开关"。现状是：课堂/自习开着静音键，App 依然会读单词 + 放音效，且用户没有开关可以关。

**需要拍板**：要么改回 `.ambient`（尊重静音键），要么补一个"静音键下仍发音"的设置项。现在两头都不沾。

### 🟡 D3 音色选择器只给 3 个，与"列出所有自然人声"的承诺不符
`Services/SpeechService.swift:41 / 197-223`

`curatedLimit = 3`，设置页音色条最多展示 3 个角色 + 「自动」。v3 §3.4 承诺"横向芯片条列出当前口音下**所有**自然人声，选择按口音分别持久化"。后果：用户特意下载了某个增强/高级音色，如果它不在前 3，就**只能看得到（音色诊断里）、选不了**，只能靠「自动」碰运气。

**建议**：至少把「自动」之外的精选列表放开到"本机已安装的全部自然人声"，或提供"全部音色"的展开视图。

### 🟡 D4 点卡即发音默认开，配对局里"选中"与"发音"手势叠加
`Model/AppSettings.swift:15`（`tapToSpeak = true`）

这是 v3 决策冻结的结果（"点卡即发音"），不算 bug，但提个醒：v1 §4.3 的原话是"配对题里点击=选中，不能再让点击=发音，否则点一下播音频拖慢节奏、自习场景很吵"。现在点左卡 = 选中 + 立即朗读，两个语义叠加。已有设置开关可关，建议在新手引导（HomeView 的 howToPlay）里把这条讲清楚，并默认引导用户在安静场景关掉。

### 🟡 D5 "新词从第 X 单元开始"是粗略估算，会误导
`Views/HomeView.swift:161`

```swift
note: rn > 0 ? "第一次学，从第 \(learned / 20 + 1) 单元开始" : "今天没有新词"
```

用「已学词数 ÷ 20」估算下一个单元。一旦用户通过**自由复习**或**单元开练**跳过顺序、学到后面的词，这个"第 X 单元"就和真实出题位置（永远是书首第一个未学词）对不上。属于文案准确性问题，可改成"从最早未学的位置继续"，或直接不写具体单元号。

---

## 三、小问题与建议

- **S1** `Engine/SenseConflict.swift:29-45`：静态缓存用 `nonisolated(unsafe) + NSLock` 双检。功能正确，但 Swift 6 严格并发下带不安全标记，且 20000 条阈值清空时在锁内 `removeAll` 有瞬时开销。可换 `NSCache` 或 actor。
- **S2** `Views/ProgressView.swift:46`：掌握度分布条宽度硬编码 `* 300`，SE（320pt）屏上略溢出（已被 `clipShape` 兜底）。建议改 `GeometryReader` 自适应。
- **S3** `Engine/SessionPlanner.swift:166-181`：`build` 末尾 `if !rest.isEmpty` 的补词兜底路径，现实中几乎不会触发（cap 恒为 5 的倍数、pool 会补齐），但 `rest + extra` 兜底可能产生歧义同屏，**且内容体检不覆盖它**（体检只压 `makeRound(25 词窗口)`，不走 `build` 的兜底）。建议给 `build` 整体补一条"最终每局两两无歧义"的断言。
- **S4** `Views/WordDetailSheet.swift:73-77`：「美式朗读 / 英式朗读」两个按钮都能点，但没有提示当前全局口音是哪个，用户可能困惑。建议当前口音对应的按钮高亮/加对勾。
- **S5** `Model/AppModel+Session.swift:340`：`skipRound` 末尾 `_ = s` 是残留代码，可删。
- **S6** `Services/SpeechService.swift:331-344`：`asyncAfter(0.028)` 的 28ms 是踩坑经验值（cancel 后立即 speak 偶发吞音），建议留一句注释说明为什么是这个数，方便后人维护。
- **S7** 自由复习引入的新词会计入 `newCount`，与 CTA 文案"自由复习 · 不占今日额度"存在口径偏差（`AppModel+Session.swift:235` 未区分 `s.free`）。因队列已空、无后续影响，暂不视为 bug，但若想严格"不占额度"，可在 `free` 局里把新词记为 `.bonus` 不累加 `newCount`。

---

## 四、上架前必须处理（不属代码 bug，但会卡发布）

- **App 图标缺失**：`Assets.xcassets` 下只有 `AccentColor` 和 `Contents.json`，没有 `AppIcon.appiconset`。当前无图标资源，真机/上架会显示空白图标并被审核驳回。
- **iPhone 锁竖屏**：`project.pbxproj` 里 `UISupportedInterfaceOrientations_iPhone = Portrait`。MatchView 里做了横屏/宽屏 560pt 的适配，但 iPhone 用不上（只有 iPad 生效）。是否给 iPhone 解锁横屏需确认。
- **Swift 版本**：工程 `SWIFT_VERSION = 6.0`，规划文档写的是 6.2+，属轻微不一致，核对一下 Xcode 版本即可。
- **产品名/包名**：`PRODUCT_BUNDLE_IDENTIFIER = com.jiandanci.app`，展示名"简单词"，与 v3 冻结一致，无问题。

---

## 结论

架构和内容管线（FSRS、出题器、歧义判定、音色打分）都很扎实，风险集中在**计数口径**（B1、B2、S7）和**交互语义**（B3、B4、D1、D2）上。最值得先修的是 **B1（完成度圆环算错）** 和 **B2（先点中文导致的假秒答）**——这两处直接污染学习数据的正确性；其次是 **B3、B4** 两个"点了不该发生的事"的交互 bug。其余多为打磨项。
