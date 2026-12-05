import SwiftUI

@main
struct ReadinessApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // HealthKit 后台唤醒 app 时也会走这里，必须每次启动都重新注册 observer
        Task { await ReadinessService.shared.startObserving() }
        return true
    }
}
