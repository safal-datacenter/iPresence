import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var controller: RPCController
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var socialSDK: DiscordSocialSDKService
    @EnvironmentObject private var lastFM: LastFMService
    @EnvironmentObject private var listenBrainz: ListenBrainzService
    let onOpenSetup: () -> Void

    private var appVersionDisplay: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    private var deviceModelDisplay: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }
        if machine == "arm64" || machine == "x86_64" {
            return "\(UIDevice.current.model) Simulator"
        }
        return "\(UIDevice.current.model) (\(machine))"
    }

    private var systemVersionDisplay: String {
        "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    private var totalSessionScrobbles: Int {
        listenBrainz.sessionListenCount + lastFM.sessionScrobbleCount
    }

    private var activeScrobblerSummary: String {
        var active: [String] = []
        if settings.listenBrainzEnabled && listenBrainz.hasToken {
            active.append("ListenBrainz")
        }
        if settings.lastFMEnabled && lastFM.isSignedIn {
            active.append(lastFM.activeEndpoint == .libreFM ? "Libre.fm" : "Last.fm")
        }
        return active.isEmpty ? "Off" : active.joined(separator: ", ")
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    if socialSDK.isAuthenticated {
                        HStack {
                            Text("Account")
                            Spacer()
                            HStack(spacing: 6) {
                                Text(socialSDK.connectedUsername.map { "@\($0)" } ?? "Signed in")
                                    .foregroundStyle(.secondary)
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(.green)
                            }
                        }

                        Button("Sign Out of Discord", role: .destructive) {
                            socialSDK.signOut()
                        }
                    } else {
                        Button {
                            Task {
                                await socialSDK.signIn()
                            }
                        } label: {
                            HStack {
                                if socialSDK.isAuthenticating {
                                    ProgressView()
                                        .padding(.trailing, 4)
                                    Text("Signing in…")
                                } else {
                                    Label("Sign In with Discord", systemImage: "person.badge.key.fill")
                                        .font(.body.weight(.semibold))
                                }
                            }
                        }
                        .disabled(socialSDK.isAuthenticating)
                    }

                    if let error = socialSDK.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button {
                        onOpenSetup()
                    } label: {
                        Label("Setup Guide & Tips", systemImage: "info.circle")
                    }
                } header: {
                    Text("Discord Account")
                } footer: {
                    Text("Uses Discord's official sign-in (OAuth2). No tokens, no setup required, and stored safely in your device's Keychain.")
                }

                Section("Presence Format") {
                    Picker("Header Name", selection: $settings.presenceNameStyle) {
                        ForEach(PresenceNameStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    if settings.presenceNameStyle == .custom {
                        TextField("Custom Header Name", text: $settings.customPresenceName)
                    }

                    Picker("Subtitle Format", selection: $settings.stateFormatStyle) {
                        ForEach(StateFormatStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    Toggle("Show Progress Bar", isOn: $settings.showTimestamps)
                    Toggle("Fetch Album Artwork", isOn: $settings.showAlbumArtwork)
                    Toggle("Animated Album Art (In-App)", isOn: $settings.showAnimatedArtwork)
                        .disabled(!settings.showAlbumArtwork)
                    Toggle("Clear When Paused", isOn: $settings.clearWhenPaused)
                }
                .onChange(of: settings.presenceNameStyle) { _ in controller.pushCurrentPresence() }
                .onChange(of: settings.stateFormatStyle) { _ in controller.pushCurrentPresence() }
                .onChange(of: settings.showTimestamps) { _ in controller.pushCurrentPresence() }
                .onChange(of: settings.showAlbumArtwork) { _ in controller.pushCurrentPresence() }
                .onChange(of: settings.showAnimatedArtwork) { _ in controller.pushCurrentPresence() }
                .onChange(of: settings.clearWhenPaused) { _ in controller.pushCurrentPresence() }

                Section {
                    Toggle("Auto-Connect on Launch", isOn: $settings.autoConnect)

                    Toggle("Remind Me When Music Plays", isOn: $settings.playbackRemindersEnabled)
                        .onChange(of: settings.playbackRemindersEnabled) { isOn in
                            if isOn && controller.notificationPermissionStatus == .notDetermined {
                                Task {
                                    await controller.requestNotificationPermission()
                                }
                            }
                        }

                    if settings.playbackRemindersEnabled && controller.notificationPermissionStatus == .notDetermined {
                        Button {
                            Task {
                                await controller.requestNotificationPermission()
                            }
                        } label: {
                            Label("Allow Reminder Notifications", systemImage: "bell.badge")
                        }
                    } else if settings.playbackRemindersEnabled && controller.notificationPermissionStatus == .denied {
                        Text("Notifications are turned off in Settings → iPresence → Notifications.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Background Keep-Alive", isOn: $settings.keepAliveEnabled)
                        .onChange(of: settings.keepAliveEnabled) { _ in
                            controller.syncKeepAliveSetting()
                        }

                    Button("Clear Artwork Cache") {
                        controller.clearArtworkCache()
                    }
                } header: {
                    Text("Automation & Reliability")
                } footer: {
                    Text("iPresence connects automatically whenever you open it. Reminder alerts gently nudge you if Apple Music is playing while you haven't connected yet. Background Keep-Alive keeps songs updating while your screen is locked.")
                }

                // MARK: - Centralized Scrobbling Section
                Section {
                    KeyValueRow(label: "Active", value: activeScrobblerSummary)

                    if totalSessionScrobbles > 0 {
                        KeyValueRow(label: "Session Scrobbles", value: "\(totalSessionScrobbles)")
                    }

                    NavigationLink {
                        ListenBrainzSettingsView()
                    } label: {
                        HStack {
                            Label("ListenBrainz", systemImage: "waveform.path.ecg")
                            Spacer()
                            Text(listenBrainz.hasToken ? (listenBrainz.verifiedUsername.map { "@\($0)" } ?? "Connected") : "Free")
                                .font(.subheadline)
                                .foregroundStyle(listenBrainz.hasToken ? .green : .secondary)
                        }
                    }

                    NavigationLink {
                        LastFMSettingsView()
                    } label: {
                        HStack {
                            Label("Last.fm / Libre.fm", systemImage: "music.note")
                            Spacer()
                            Text(lastFM.isSignedIn ? (lastFM.username.isEmpty ? "Connected" : "@\(lastFM.username)") : "Not connected")
                                .font(.subheadline)
                                .foregroundStyle(lastFM.isSignedIn ? .green : .secondary)
                        }
                    }
                } header: {
                    Text("Scrobbling")
                } footer: {
                    Text("Keep track of every song you play with free ListenBrainz, Libre.fm, or Last.fm scrobbling.")
                }

                // MARK: - About & Device Info
                Section("About") {
                    KeyValueRow(label: "Version", value: appVersionDisplay)
                    KeyValueRow(label: "Device", value: deviceModelDisplay)
                    KeyValueRow(label: "System", value: systemVersionDisplay)
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                controller.refreshNotificationPermissionStatus()
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - ListenBrainz Detail Settings

private struct ListenBrainzSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var listenBrainz: ListenBrainzService
    @State private var listenBrainzToken = ""

    var body: some View {
        Form {
            Section {
                Toggle("Enable ListenBrainz", isOn: $settings.listenBrainzEnabled)

                if listenBrainz.hasToken {
                    KeyValueRow(label: "Account", value: listenBrainz.verifiedUsername.map { "@\($0)" } ?? "Connected")
                    KeyValueRow(label: "Session Listens", value: "\(listenBrainz.sessionListenCount)")
                    if listenBrainz.pendingQueueCount > 0 {
                        KeyValueRow(label: "Offline Queue", value: "\(listenBrainz.pendingQueueCount)")
                    }
                    if let lastTitle = listenBrainz.lastSubmittedTitle {
                        KeyValueRow(label: "Last Scrobbled", value: lastTitle)
                    }
                    Button("Disconnect ListenBrainz", role: .destructive) {
                        listenBrainzToken = ""
                        listenBrainz.clearToken()
                    }
                } else {
                    SecureField("User Token (from listenbrainz.org)", text: $listenBrainzToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline.monospaced())

                    if let error = listenBrainz.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task {
                            let ok = await listenBrainz.saveAndValidateToken(listenBrainzToken)
                            if ok {
                                settings.listenBrainzEnabled = true
                            }
                        }
                    } label: {
                        if listenBrainz.isValidating {
                            ProgressView()
                        } else {
                            Text("Connect ListenBrainz")
                        }
                    }
                    .disabled(listenBrainz.isValidating || listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } footer: {
                Text("100% free and open-source. Copy your User Token from listenbrainz.org/settings/. If you already use Last.fm, ListenBrainz can also import your Last.fm history automatically.")
            }
        }
        .navigationTitle("ListenBrainz")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Last.fm / Libre.fm Detail Settings

private struct LastFMSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var lastFM: LastFMService
    @Environment(\.openURL) private var openURL

    @State private var lastFMAPIKey = ""
    @State private var lastFMSecret = ""
    @State private var lastFMUser = ""
    @State private var lastFMPassword = ""
    @State private var showLegacyLastFMAuth = false

    var body: some View {
        Form {
            Section {
                Toggle("Enable \(lastFM.activeEndpoint.rawValue)", isOn: $settings.lastFMEnabled)

                Picker("Service", selection: $lastFM.activeEndpoint) {
                    ForEach(ScrobbleEndpoint.allCases) { endpoint in
                        Text(endpoint.rawValue).tag(endpoint)
                    }
                }
                .disabled(lastFM.isSignedIn)

                if lastFM.isSignedIn {
                    KeyValueRow(label: "Account", value: lastFM.username.isEmpty ? "Connected" : "@\(lastFM.username)")
                    KeyValueRow(label: "Session Scrobbles", value: "\(lastFM.sessionScrobbleCount)")
                    if lastFM.pendingQueueCount > 0 {
                        KeyValueRow(label: "Offline Queue", value: "\(lastFM.pendingQueueCount)")
                    }
                    if let lastTitle = lastFM.lastScrobbledTrackTitle {
                        KeyValueRow(label: "Last Scrobbled", value: lastTitle)
                    }
                    Button("Sign Out", role: .destructive) {
                        lastFM.signOut()
                        settings.lastFMUsername = ""
                    }
                } else {
                    TextField("API Key", text: $lastFMAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline.monospaced())

                    SecureField("Shared Secret", text: $lastFMSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline.monospaced())

                    if let error = lastFM.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task {
                            if let authURL = await lastFM.beginWebAuth(apiKey: lastFMAPIKey, sharedSecret: lastFMSecret) {
                                openURL(authURL)
                            }
                        }
                    } label: {
                        if lastFM.isAuthenticating {
                            ProgressView()
                        } else {
                            Label("Open Authorization Page", systemImage: "safari")
                        }
                    }
                    .disabled(lastFM.isAuthenticating || lastFMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || lastFMSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if lastFM.pendingWebAuthToken != nil {
                        Button {
                            Task {
                                let ok = await lastFM.completeWebAuth()
                                if ok {
                                    settings.lastFMUsername = lastFM.username
                                    settings.lastFMEnabled = true
                                }
                            }
                        } label: {
                            Label("Complete Sign-In", systemImage: "checkmark.circle")
                        }
                        .disabled(lastFM.isAuthenticating)
                    }

                    DisclosureGroup("Password Sign-In (Legacy)", isExpanded: $showLegacyLastFMAuth) {
                        TextField("Username", text: $lastFMUser)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        SecureField("Password", text: $lastFMPassword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button {
                            Task {
                                let ok = await lastFM.signIn(
                                    apiKey: lastFMAPIKey,
                                    sharedSecret: lastFMSecret,
                                    username: lastFMUser,
                                    password: lastFMPassword
                                )
                                if ok {
                                    settings.lastFMUsername = lastFM.username
                                    settings.lastFMEnabled = true
                                    lastFMPassword = ""
                                }
                            }
                        } label: {
                            Text("Sign In with Password")
                        }
                        .disabled(lastFM.isAuthenticating)
                    }
                }
            } footer: {
                Text("Libre.fm is always free. On Last.fm, free accounts can scrobble with existing API keys using Web Auth (no password needed).")
            }
        }
        .navigationTitle("Last.fm / Libre.fm")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if lastFMAPIKey.isEmpty, let key = KeychainHelper.loadString(account: KeychainHelper.lastFMAPIKeyAccount) {
                lastFMAPIKey = key
            }
            if lastFMSecret.isEmpty, let secret = KeychainHelper.loadString(account: KeychainHelper.lastFMSecretAccount) {
                lastFMSecret = secret
            }
            if lastFMUser.isEmpty && !settings.lastFMUsername.isEmpty {
                lastFMUser = settings.lastFMUsername
            }
        }
    }
}

private struct KeyValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}