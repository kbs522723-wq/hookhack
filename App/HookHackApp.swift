import SwiftUI

@main
struct HookHackApp: App {
    @UIApplicationDelegateAdaptor(NotificationResponses.self) private var notifications
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
        }
    }
}
