import SwiftUI

@main
struct JiandanciApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.boot() }
                // 外观由设置驱动：跟随系统 / 亮色 / 暗色。
                .preferredColorScheme(model.settings.theme.colorScheme)
                .tint(Palette.accent)
        }
    }
}
