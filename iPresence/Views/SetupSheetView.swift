import SwiftUI

struct SetupSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                // MARK: - Main Setup Guide
                Section {
                    SetupStepRow(
                        number: "1",
                        title: "Sign in with Discord",
                        detail: "Tap Sign In with Discord on the Presence tab or in Settings. Everything is already pre-configured — no setup or tokens needed."
                    )
                    SetupStepRow(
                        number: "2",
                        title: "Allow Apple Music Access",
                        detail: "Tap Allow Apple Music Access when asked so iPresence can read the song title, artist, album, and cover art."
                    )
                    SetupStepRow(
                        number: "3",
                        title: "Play a song & you're live",
                        detail: "Start any song in Apple Music. iPresence connects automatically on launch and shows your song on Discord."
                    )
                } header: {
                    Text("Quick Start (30 Seconds)")
                } footer: {
                    Text("Works on iPhone & iPad (iOS / iPadOS 15+) via IPA. Everything uses Discord's official ToS-safe Social SDK.")
                }

                // MARK: - Mini Guides for Extra Features
                Section("More Features") {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("iPresence connects automatically every time you open the app.")
                                .font(.subheadline)
                            Text("Apple doesn't allow sideloaded apps to auto-start after a restart, so here's the easy hands-free trick:")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text("1. Open the **Shortcuts** app → **Automation**.\n2. Tap **+** → **App** → pick **Music** → **Is Opened** → **Run Immediately**.\n3. Choose **Open App** → pick **iPresence**.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } label: {
                        Label("Auto-Connect & Shortcuts", systemImage: "bolt.circle.fill")
                    }

                    DisclosureGroup {
                        Text("If Apple Music starts playing while iPresence isn't connected, iPresence sends a friendly reminder notification so you can tap in and turn it on. You can toggle this anytime in **Settings → Automation & Reliability**.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } label: {
                        Label("Reminder Notifications", systemImage: "bell.badge.fill")
                    }

                    DisclosureGroup {
                        Text("**Background Keep-Alive** plays a silent audio loop alongside Apple Music so iOS keeps updating your Discord status even when your screen is locked. Leave it on in Settings for the best reliability.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } label: {
                        Label("Background Keep-Alive", systemImage: "moon.zzz.fill")
                    }

                    DisclosureGroup {
                        Text("In **Settings → Presence Format**, customize the header name, subtitle format, progress bar, and animated album covers. Animated motion covers play inside iPresence when available on Apple Music, while Discord receives the high-resolution static cover.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } label: {
                        Label("Presence Style & Animated Art", systemImage: "photo.fill")
                    }

                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("**ListenBrainz (Recommended, Free):** Paste your User Token from `listenbrainz.org/settings/` in Settings. It can also import your Last.fm history automatically.")
                            Text("**Libre.fm & Last.fm:** Libre.fm is always free. Existing Last.fm API keys work with Web Auth (no password needed).")
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                    } label: {
                        Label("Scrobbling (Free)", systemImage: "waveform.path.ecg")
                    }

                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("iPresence never asks for your password or personal Discord token. Your sign-in session is saved privately in your device's Keychain.")
                            Text("Third-party apps show a native **Current Activity** card with cover art, title, artist, album, and progress bar. Discord reserves the green Spotify widget and Listen Along button exclusively for Spotify.")
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                    } label: {
                        Label("Safety & Privacy", systemImage: "lock.shield.fill")
                    }
                }
            }
            .navigationTitle("Setup Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct SetupStepRow: View {
    let number: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.accentColor, in: Circle())
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}