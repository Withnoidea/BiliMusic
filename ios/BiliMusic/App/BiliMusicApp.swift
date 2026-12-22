import SwiftUI

@main
@MainActor
struct BiliMusicApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appModel: AppModel

    init() {
        let services = AppServices.shared
        _appModel = State(initialValue: AppModel(services: services))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appModel)
                .onAppear {
                    appModel.bootstrap()
                }
        }
    }
}
