# 简单词

纯离线的 iOS 背单词 App。左右两列英汉配对，按反应时评级，FSRS 间隔重复安排复习。无账号、无网络请求、无第三方依赖。

- 平台：iOS 17.0+，Swift 6，SwiftUI
- 词库：四级 / 六级 / 托福 / 雅思，共 10,513 词，SQLite 打包进 Bundle
- 发音：系统 `AVSpeechSynthesizer`，支持美音/英音与本机全部自然人声

## 功能

- 英汉配对练习，每局 5 对，两列分别乱序；同屏释义经冲突检测，不会出现两个中文都能匹配同一单词
- 四级评级（生疏 / 模糊 / 记得 / 秒答），反应时与评级共同驱动 FSRS-lite 调度，目标留存 0.9
- 今日队列：每日新词 + 到期复习，另支持按单元练习和自由复习
- 连胜、日统计、掌握度分布、生词本、学习记录导出
- 学习进度存本机 SQLite，日志只追加，可由日志重放重建调度状态

## 工程结构

```
ios/Jiandanci/
├── Engine/      FSRS 调度、出题规划、释义冲突判定、内容质检（纯值语义，可单测）
├── Model/       AppModel（Observable）、会话状态、设置
├── Data/        libsqlite3 薄封装、只读词库、用户进度库
├── Services/    语音合成、音效
└── Views/       SwiftUI 页面
tools/content/   词库内容管线（Python 3 标准库）
prototype/       早期交互原型（HTML/JS）
```

## 构建运行

用 Xcode 打开 `ios/Jiandanci.xcodeproj`，选择模拟器或自己的开发者账号真机运行（已配置自动签名，Team 需替换为你自己的）。

命令行构建：

```bash
cd ios
xcodebuild build -project Jiandanci.xcodeproj -scheme Jiandanci \
  -destination 'generic/platform=iOS Simulator'
```

真机安装：

```bash
xcodebuild build -project Jiandanci.xcodeproj -scheme Jiandanci \
  -destination 'id=<设备UDID>' -derivedDataPath build
xcrun devicectl device install app --device <设备UDID> build/Build/Products/Debug-iphoneos/Jiandanci.app
```

## 测试

```bash
cd ios
xcodebuild test -project Jiandanci.xcodeproj -scheme Jiandanci \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

包含引擎调度、出题规划、释义冲突、存储读写等 15 个用例，并附带 2 万局配对零歧义的压测夹具。

## 词库管线

ECDICT 原始词典经考纲筛选、词条准入、释义归一与人工校正后，生成打包用的 `lexicon.sqlite`。管线只用 Python 3 标准库，细节见 [tools/content/README.md](tools/content/README.md)。

```bash
python3 tools/content/build_lexicon.py
```

## 隐私

App 不发起任何网络请求，不收集数据。学习进度、设置、生词本均保存在本机 Application Support 目录，卸载即删除。

## 许可

词库数据来自 [ECDICT](https://github.com/skywind3000/ECDICT)，MIT License，见 [data/raw/ECDICT-LICENSE](data/raw/ECDICT-LICENSE)。
