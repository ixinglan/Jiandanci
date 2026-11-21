import SwiftUI

@main
struct JiandanciApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.boot() }
                .preferredColorScheme(.dark)
                .tint(Palette.accent)
        }
    }
}