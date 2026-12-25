import SwiftUI

struct SettingsView: View {
    @Environment(RPCController.self) private var controller
    let onOpenSetup: () -> Void

    @State private var tokenDraft: String = ""
    @State private var showToken = false
    @State private var showSavedConfirmation = false

    @State private var lastFMAPIKey = ""
    @State private var lastFMSecret = ""
    @State private var lastFMUser = ""
    @State private var lastFMPassword = ""
    @State private var listenBrainzToken = ""

    var body: some View {
        @Bindable var settings = controller.settings

        NavigationStack {
            Form {
                Section {
                    HStack {
                        Group {
                            if showToken {
                                TextField("Paste Discord token", text: $tokenDraft)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            } else {
                                SecureField("Paste Discord token", text: $tokenDraft)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                        }
                        .font(.subheadline.monospaced())

                        Button {
                            showToken.toggle()
                        } label: {
                            Image(systemName: showToken ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack {
                        Button("Save Token") {
                            if controller.updateToken(tokenDraft) {
                                showSavedConfirmation = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                    showSavedConfirmation = false
                                }
                            } else {
                                showSavedConfirmation = false
                            }
                        }
                        .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        if showSavedConfirmation && controller.tokenSaveError == nil {
                            Label("Saved", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        } else if controller.hasSavedToken {
                            Button("Clear", role: .destructive) {
                                tokenDraft = ""
                                controller.updateToken("")
                                showSavedConfirmation = false
                            }
                            .font(.subheadline)
                        }
                    }

                    if let error = controller.tokenSaveError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    TextField("Discord Application ID (Optional)", text: $settings.applicationID)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if controller.hasSavedToken &&
                        !controller.gateway.connectionState.isConnected &&
                        !controller.isActivelyConnecting {
                        Button {
                            controller.connect()
                        } label: {
                            Label("Connect to Discord", systemImage: "bolt.fill")
                        }
                    }

                    Button {
                        onOpenSetup()
                    } label: {
                        Label("How to find your token & App ID", systemImage: "info.circle")
                    }
                } header: {
                    Text("Discord Account")
                } footer: {
                    if !controller.isApplicationIDValid {
                        Text("Application ID should be the numeric ID (17\u{2013}20 digits) from the Discord Developer Portal. Artwork is disabled until it is valid.")
                            .foregroundStyle(.red)
                    } else {
                        Text("Stored securely in the iOS Keychain. Adding a Discord Application ID enables automatic album cover art via Discord's external-assets proxy.")
                    }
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

                    Picker("Account Status", selection: $settings.discordStatus) {
                        ForEach(DiscordUserStatus.allCases) { status in
                            Text(status.displayName).tag(status)
                        }
                    }

                    Toggle("Show Progress Bar", isOn: $settings.showTimestamps)
                    Toggle("Fetch Album Artwork", isOn: $settings.showAlbumArtwork)
                    Toggle("Clear When Paused", isOn: $settings.clearWhenPaused)

                    TextField("Fallback Asset Key (Optional)", text: $settings.defaultLargeImageKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .onChange(of: settings.presenceNameStyle) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.stateFormatStyle) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.discordStatus) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.showTimestamps) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.showAlbumArtwork) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.clearWhenPaused) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.applicationID) { _, _ in controller.schedulePresenceRefresh() }
                .onChange(of: settings.defaultLargeImageKey) { _, _ in controller.schedulePresenceRefresh() }

                Section {
                    Toggle("Keep Mobile Push Notifications", isOn: $settings.keepMobileNotifications)
                        .onChange(of: settings.keepMobileNotifications) { _, _ in
                            controller.pushCurrentPresence()
                        }

                    Toggle("Background Keep-Alive", isOn: $settings.keepAliveEnabled)
                        .onChange(of: settings.keepAliveEnabled) { _, _ in
                            controller.syncKeepAliveSetting()
                        }

                    Toggle("Auto-Connect on Launch", isOn: $settings.autoConnect)

                    Button("Clear Artwork Cache") {
                        controller.clearArtworkCache()
                    }
                } header: {
                    Text("Background & Reliability")
                } footer: {
                    Text("Keep Mobile Push Notifications sends afk: true so Discord keeps delivering phone alerts while your Rich Presence stays visible. Tip: setting Account Status to Idle makes push notifications even more reliable. Background Keep-Alive uses a silent audio loop mixed with Apple Music (.mixWithOthers).")
                }

                Section {
                    Toggle("Enable ListenBrainz (Free)", isOn: $settings.listenBrainzEnabled)

                    if controller.listenBrainz.hasToken {
                        LabeledContent("Account", value: controller.listenBrainz.verifiedUsername.map { "@\($0)" } ?? "Connected")
                        LabeledContent("Session Listens", value: "\(controller.listenBrainz.sessionListenCount)")
                        if controller.listenBrainz.pendingQueueCount > 0 {
                            LabeledContent("Offline Queue", value: "\(controller.listenBrainz.pendingQueueCount)")
                        }
                        if let lastTitle = controller.listenBrainz.lastSubmittedTitle {
                            LabeledContent("Last Scrobbled", value: lastTitle)
                        }
                        Button("Disconnect ListenBrainz", role: .destructive) {
                            listenBrainzToken = ""
                            controller.listenBrainz.clearToken()
                        }
                    } else {
                        SecureField("User Token (from listenbrainz.org)", text: $listenBrainzToken)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.subheadline.monospaced())

                        if let error = controller.listenBrainz.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        Button {
                            Task {
                                let ok = await controller.listenBrainz.saveAndValidateToken(listenBrainzToken)
                                if ok {
                                    settings.listenBrainzEnabled = true
                                }
                            }
                        } label: {
                            if controller.listenBrainz.isValidating {
                                ProgressView()
                            } else {
                                Text("Connect ListenBrainz")
                            }
                        }
                        .disabled(controller.listenBrainz.isValidating || listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("Scrobbling \u{2014} ListenBrainz (Free)")
                } footer: {
                    Text("100% free, no API key or paid plan required. Grab your User Token from listenbrainz.org/settings/. You can also link Last.fm inside ListenBrainz settings to mirror scrobbles there automatically.")
                }

                Section {
                    Toggle("Enable Last.fm Scrobbling", isOn: $settings.lastFMEnabled)

                    if controller.lastFM.isSignedIn {
                        LabeledContent("Account", value: controller.lastFM.username.isEmpty ? "Connected" : "@\(controller.lastFM.username)")
                        LabeledContent("Session Scrobbles", value: "\(controller.lastFM.sessionScrobbleCount)")
                        if controller.lastFM.pendingQueueCount > 0 {
                            LabeledContent("Offline Queue", value: "\(controller.lastFM.pendingQueueCount)")
                        }
                        if let lastTitle = controller.lastFM.lastScrobbledTrackTitle {
                            LabeledContent("Last Scrobbled", value: lastTitle)
                        }
                        Button("Sign Out of Last.fm", role: .destructive) {
                            controller.lastFM.signOut()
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

                        TextField("Last.fm Username", text: $lastFMUser)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        SecureField("Last.fm Password", text: $lastFMPassword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if let error = controller.lastFM.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        Button {
                            Task {
                                let ok = await controller.lastFM.signIn(
                                    apiKey: lastFMAPIKey,
                                    sharedSecret: lastFMSecret,
                                    username: lastFMUser,
                                    password: lastFMPassword
                                )
                                if ok {
                                    settings.lastFMUsername = controller.lastFM.username
                                    settings.lastFMEnabled = true
                                    lastFMPassword = ""
                                }
                            }
                        } label: {
                            if controller.lastFM.isAuthenticating {
                                ProgressView()
                            } else {
                                Text("Sign In to Last.fm")
                            }
                        }
                        .disabled(controller.lastFM.isAuthenticating)
                    }
                } header: {
                    Text("Last.fm Scrobbling (Requires API Key / Pro)")
                } footer: {
                    Text("Optional if you already have a Last.fm API Key and Shared Secret (new keys currently require Last.fm Pro). Your password is sent once to obtain a session key and is never stored.")
                }

                Section("About") {
                    LabeledContent("Version", value: "1.0.0")
                    LabeledContent("Target OS", value: "iOS 18+")
                    LabeledContent("Provisioning", value: "Free Apple ID / Sideload")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Settings")
            .onAppear {
                if tokenDraft.isEmpty, let existing = KeychainHelper.loadToken() {
                    tokenDraft = existing
                }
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
}
