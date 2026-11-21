import SwiftUI

/// App 的常驻外壳：四个 Tab + 一个全屏学习流程。
///
/// 配对与结算共用同一个 `fullScreenCover`，靠 `showResult` 在容器内切换内容。
/// 如果各用一个 cover，结算时会先 dismiss 再 present，iOS 上有概率把结果页吞掉，
/// 用户看到的就是「一局打完白屏」。
struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            HomeView()
                .tag(Screen.home)
                .tabItem { Label("今日", systemImage: "house.fill") }

            BooksView()
                .tag(Screen.books)
                .tabItem { Label("词书", systemImage: "books.vertical.fill") }

            ProgressView()
                .tag(Screen.progress)
                .tabItem { Label("进度", systemImage: "chart.bar.xaxis") }

            SettingsView()
                .tag(Screen.settings)
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
        .tint(Palette.accent)
        .fullScreenCover(isPresented: sessionFlow) {
            SessionFlowView()
                .environment(model)
        }
        .sheet(item: $model.detailWord) { word in
            WordDetailSheet(word: word)
                .environment(model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .overlay(alignment: .top) { ToastOverlay() }
    }

    private var sessionFlow: Binding<Bool> {
        Binding(
            get: { model.showMatch || model.showResult },
            set: { presented in
                guard !presented else { return }
                model.showMatch = false
                model.showResult = false
                model.session = nil
            })
    }
}

/// 学习流程容器：同一张全屏里先配对、再结算。
struct SessionFlowView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.showResult {
                ResultView()
            } else {
                MatchView()
            }
        }
        .sheet(item: $model.detailWord) { word in
            WordDetailSheet(word: word)
                .environment(model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .overlay(alignment: .top) { ToastOverlay() }
    }
}

/// 全局轻提示。出现在安全区下方，不拦截点击。
struct ToastOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let t = model.toastMessage {
            ToastView(toast: t)
                .padding(.top, 8)
                .padding(.horizontal, Metrics.gutter)
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: t.id)
        }
    }
}
