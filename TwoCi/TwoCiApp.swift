import SwiftUI

@main
struct TwoCiApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            SplashGateView()
        }
    }
}
