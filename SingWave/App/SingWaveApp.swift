import SwiftUI

@main
struct SingWaveApp: App {
    @StateObject private var appState = AppState()

    init() {
        // Force dark theme for the karaoke neon UI.
        UINavigationBar.appearance().largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().titleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().tintColor = .white
        UITabBar.appearance().isHidden = true
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(appState)
                .environmentObject(appState.player)
                .preferredColorScheme(.dark)
        }
    }
}
