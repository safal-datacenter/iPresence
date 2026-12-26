import SwiftUI

struct SetupSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("1. Free Provisioning (No Paid Account)") {
                    Label("iPresence uses zero paid entitlements — no Push Notifications, iCloud, or App Groups.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.primary)
                    Text("You can install it on iOS 18 with a free Apple ID in Xcode, or download the unsigned `.ipa` from GitHub Actions and sideload it with SideStore, AltStore, or Sideloadly.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("2. Official Discord Webhook (Recommended & ToS-Safe)") {
                    Text("Discord's official Social SDK RPC does not support iOS. The cleanest, 100% ToS-compliant option on iPhone is a **Channel Webhook**:")
                        .font(.subheadline)
                    Text("1. Open any Discord server you own → **Channel Settings** → **Integrations** → **Webhooks** → **New Webhook**.\n2. Copy the Webhook URL and paste it in **Settings → Discord Connection → Official Webhook (ToS-Safe)**.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("iPresence edits a single Now Playing embed in place instead of spamming new messages, and requires no personal user token.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("3. Alternative: Gateway Presence (Profile Activity)") {
                    Text("If you want a live \"Listening to\" card on your Discord profile, switch Connection Mode to **Gateway Presence (Token)** and optionally add a free **Application ID** from `discord.com/developers/applications` for album artwork.")
                        .font(.subheadline)
                    Label {
                        Text("Heads up: Automating a personal Discord account token is against Discord's Terms of Service. Use at your own discretion and never share your token with anyone.")
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section("4. Free Scrobbling (ListenBrainz / Libre.fm / Last.fm)") {
                    Text("• **ListenBrainz (Best Free Option):** No API key needed. Paste your User Token from `listenbrainz.org/settings/` and optionally mirror scrobbles to Last.fm inside ListenBrainz settings.\n• **Libre.fm:** Always free, works with the built-in Web Auth flow.\n• **Last.fm:** Free accounts can still scrobble with existing API keys using **Web Auth** (no password entered). Creating a *new* Last.fm API key requires Pro as of Dec 2026.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("5. Allow Apple Music Access") {
                    Text("On the Presence tab, tap **Allow Apple Music Access**, play any song in Apple Music, and tap **Start Webhook Updates** or **Connect to Discord**.")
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
