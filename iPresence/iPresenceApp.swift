import SwiftUI

@main
struct iPresenceApp: App {
    @StateObject private var controller = RPCController()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
                .environmentObject(controller.settings)
                .environmentObject(controller.musicMonitor)
                .environmentObject(controller.socialSDK)
                .environmentObject(controller.keepAlive)
                .environmentObject(controller.lastFM)
                .environmentObject(controller.listenBrainz)
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        controller.handleSceneBecameActive()
                    }
                }
        }
    }
}