import AppIntents
import OfferKit
import SwiftUI

/// Swiping the app away must take the panel with it.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func applicationWillTerminate(_ application: UIApplication) { LiveActivityController.endAllNow() }
}

/// Makes "Start watching" ready for Siri, the Action button, Back Tap and Shortcuts automations.
struct GigsieveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartWatchingIntent(), phrases: ["Start watching with \(.applicationName)", "Start \(.applicationName)"],
                    shortTitle: "Start watching", systemImageName: "eye")
        AppShortcut(intent: FlipEyeIntent(), phrases: ["Open or close the eye in \(.applicationName)"],
                    shortTitle: "Eye open or closed", systemImageName: "eye.slash")
    }
}

@main
struct GigsieveApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // Created at launch, also when only the Control Center button woke the app.
    @StateObject private var model: AppModel

    init() {
        #if targetEnvironment(simulator)
        Platform.neutralNames = !Set(ProcessInfo.processInfo.arguments).isDisjoint(with: ["-shots", "-neutral"])
        #endif
        let m = AppModel.shared
        _model = StateObject(wrappedValue: m)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .task { ProStore.shared.start() }
                .task { await ShotsTour.runIfRequested(model) }
                #if targetEnvironment(simulator)
                .task {
                    guard ProcessInfo.processInfo.arguments.contains("-fakewatch") else { return }
                    model.consented = true
                    model.activePlatform = .uberEats
                    model.setEye(true)
                }
                #endif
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
                SettingsView().tabItem { Label("Settings", systemImage: "slider.horizontal.3") }.tag(AppModel.Tab.settings)
            }
            .tint(Theme.accent)
            .sheet(isPresented: $model.showPro) { ProView() }
            .sheet(item: $model.shotSheet) { s in
                NavigationStack { if s == .advanced { AdvancedView() } else { DiagnosticsView() } }
            }
        } else {
            ConsentView()
        }
    }
}

enum Theme {
    /// Lighter in dark mode, where the deep teal would sink into the black.
    static let accent = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.16, green: 0.62, blue: 0.65, alpha: 1) : UIColor(red: 0.07, green: 0.42, blue: 0.45, alpha: 1)
    })
    static let take = Color(red: 0.12, green: 0.62, blue: 0.36)
    static let skip = Color(red: 0.82, green: 0.24, blue: 0.22)
    static let close = Color(red: 0.90, green: 0.62, blue: 0.10)

    static func color(_ k: Verdict.Kind) -> Color {
        switch k { case .take: return take; case .skip: return skip; case .close: return close }
    }
    /// Deep enough for white text in bright sun.
    static func gradient(_ k: Verdict.Kind?) -> LinearGradient {
        let c: [Color]
        switch k {
        case .take: c = [Color(red: 0.05, green: 0.50, blue: 0.30), Color(red: 0.01, green: 0.29, blue: 0.21)]
        case .skip: c = [Color(red: 0.72, green: 0.17, blue: 0.19), Color(red: 0.40, green: 0.06, blue: 0.13)]
        case .close: c = [Color(red: 0.66, green: 0.40, blue: 0.03), Color(red: 0.40, green: 0.22, blue: 0.02)]
        case nil: c = [Color(red: 0.07, green: 0.42, blue: 0.45), Color(red: 0.03, green: 0.17, blue: 0.22)]
        }
        return LinearGradient(colors: c, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static func word(_ k: Verdict.Kind) -> String {
        switch k { case .take: return "TAKE"; case .skip: return "SKIP"; case .close: return "CLOSE CALL" }
    }
}
