import OfferKit
import SwiftUI

@main
struct GigsieveApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .task { await ShotsTour.runIfRequested(model) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.consented {
            TabView(selection: $model.tab) {
                LiveView().tabItem { Label("Live", systemImage: "dot.radiowaves.left.and.right") }.tag(AppModel.Tab.live)
                WeekView().tabItem { Label("Week", systemImage: "calendar") }.tag(AppModel.Tab.week)
                SettingsView().tabItem { Label("Rules", systemImage: "slider.horizontal.3") }.tag(AppModel.Tab.settings)
            }
            .tint(Theme.accent)
            .sheet(isPresented: $model.showDiagnosticsForShots) { NavigationStack { DiagnosticsView() } }
        } else {
            ConsentView()
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.07, green: 0.42, blue: 0.45)
    static let take = Color(red: 0.12, green: 0.62, blue: 0.36)
    static let skip = Color(red: 0.82, green: 0.24, blue: 0.22)
    static let close = Color(red: 0.90, green: 0.62, blue: 0.10)

    static func color(_ k: Verdict.Kind) -> Color {
        switch k { case .take: return take; case .skip: return skip; case .close: return close }
    }
    static func word(_ k: Verdict.Kind) -> String {
        switch k { case .take: return "TAKE"; case .skip: return "SKIP"; case .close: return "CLOSE CALL" }
    }
}
