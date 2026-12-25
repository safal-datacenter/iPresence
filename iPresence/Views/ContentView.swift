import SwiftUI

struct ContentView: View {
    @Environment(RPCController.self) private var controller
    @State private var showSetupSheet = false

    var body: some View {
        TabView {
            NowPlayingView(onOpenSetup: { showSetupSheet = true })
                .tabItem {
                    Label("Presence", systemImage: "waveform.circle.fill")
                }

            SettingsView(onOpenSetup: { showSetupSheet = true })
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }

            LogsView()
                .tabItem {
                    Label("Logs", systemImage: "terminal.fill")
                }
        }
        .sheet(isPresented: $showSetupSheet) {
            SetupSheetView()
                .environment(controller)
        }
        .onAppear {
            if !controller.settings.hasSeenSetupGuide && !controller.hasSavedToken {
                showSetupSheet = true
                controller.settings.hasSeenSetupGuide = true
            }
        }
    }
}
