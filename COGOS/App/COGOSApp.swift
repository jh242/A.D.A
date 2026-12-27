import SwiftUI
import UIKit

/// Instantiates `AppState.shared` synchronously on launch so `CBCentralManager`
/// exists immediately before CoreBluetooth delivers `willRestoreState`.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Task { @MainActor in
            AppState.shared.start()
        }
        return true
    }
}

@main
struct COGOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    private let appState = AppState.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appState)
                .environment(appState.session)
                .environment(appState.display)
                .environment(appState.logStore)
                .onChange(of: scenePhase) { _, newPhase in
                    appState.session.handleScenePhase(newPhase)
                    if newPhase == .active {
                        Task { await appState.glance.reconcileDeadline() }
                    }
                }
        }
    }
}
