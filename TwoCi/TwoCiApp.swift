import SwiftUI

@main
struct TwoCiApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        BrandFont.styleBars()
    }

    var body: some Scene {
        WindowGroup {
            SplashGateView()
                // Montserrat by default; prose opts into Source Serif with
                // .reading(...).
                .font(.display(.body, .medium))
        }
    }
}
