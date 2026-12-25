import SwiftUI

@main
struct iPresenceApp: App {
    @State private var controller = RPCController()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(controller)
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        controller.handleSceneBecameActive()
                    }
                }
        }
    }
}
