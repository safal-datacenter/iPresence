import SwiftUI

struct SetupSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("1. Free Provisioning (No Paid Account)") {
                    Label("iPresence uses zero paid entitlements — no Push Notifications, iCloud, or App Groups.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.primary)
                    Text("You can install it on iOS 17+ with a free Apple ID in Xcode, or download the unsigned `.ipa` from GitHub Actions and sideload it with SideStore, AltStore, or Sideloadly.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("2. Optional: Discord Application ID") {
                    Text("To display real album cover artwork on Discord, create a free app at the Discord Developer Portal (`discord.com/developers/applications`), copy its **Application ID**, and paste it into Settings.")
                        .font(.subheadline)
                }

                Section("3. Connect Your Discord Token") {
                    Text("iPresence connects directly to the Discord Gateway (`wss://gateway.discord.gg`) from your iPhone and stores your token only in the encrypted iOS Keychain.")
                        .font(.subheadline)
                    Label {
                        Text("Heads up: Automating a personal Discord account token is against Discord's Terms of Service. Use at your own discretion and never share your token with anyone.")
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section("4. Allow Apple Music Access") {
                    Text("On the Presence tab, tap **Allow Apple Music Access**, play any song in Apple Music, and tap **Connect to Discord**.")
                        .font(.subheadline)
                }
            }
            .navigationTitle("Quick Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}
