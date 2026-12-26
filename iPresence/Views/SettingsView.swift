import SwiftUI

struct SettingsView: View {
    @Environment(RPCController.self) private var controller
    @Environment(\.openURL) private var openURL
    let onOpenSetup: () -> Void

    @State private var tokenDraft: String = ""
    @State private var showToken = false
    @State private var showSavedConfirmation = false

    @State private var webhookDraft: String = ""
    @State private var showWebhook = false
    @State private var showWebhookSaved = false

    @State private var lastFMAPIKey = ""
    @State private var lastFMSecret = ""
    @State private var lastFMUser = ""
    @State private var lastFMPassword = ""
    @State private var showLegacyLastFMAuth = false
    @State private var listenBrainzToken = ""

    var body: some View {
        @Bindable var settings = controller.settings
        @Bindable var lastFM = controller.lastFM

        NavigationStack {
            Form {
                Section {
                    Picker("Connection Mode", selection: Binding(
                        get: { controller.settings.discordConnectionMode },
                        set: { controller.switchConnectionMode(to: $0) }
                    )) {
                        ForEach(DiscordConnectionMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    if settings.discordConnectionMode == .webhook {
                        HStack {
                            Group {
                                if showWebhook {
                                    TextField("https://discord.com/api/webhooks/…", text: $webhookDraft)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                } else {
                                    SecureField("https://discord.com/api/webhooks/…", text: $webhookDraft)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                            }
                            .font(.subheadline.monospaced())

                            Button {
                                showWebhook.toggle()
                            } label: {
                                Image(systemName: showWebhook ? "eye.slash" : "eye")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        if let error = controller.webhook.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        HStack {
                            Button("Save Webhook URL") {
                                if controller.webhook.saveWebhookURL(webhookDraft) {
                                    showWebhookSaved = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                        showWebhookSaved = false
                                    }
                                }
                            }
                            .disabled(webhookDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Spacer()

                            if showWebhookSaved {
                                Label("Saved", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else if controller.webhook.hasSavedWebhook {
                                Button("Clear", role: .destructive) {
                                    webhookDraft = ""
                                    controller.webhook.saveWebhookURL("")
                                }
                                .font(.subheadline)
                            }
                        }

                        if controller.webhook.hasSavedWebhook {
                            Button("Start Fresh Embed Message") {
                                controller.webhook.resetMessageThread()
                                controller.pushCurrentPresence()
                            }
                        }
                    } else {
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
                                controller.updateToken(tokenDraft)
                                showSavedConfirmation = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                    showSavedConfirmation = false
                                }
                            }
                            .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Spacer()

                            if showSavedConfirmation {
                                Label("Saved", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else if controller.hasSavedToken {
                                Button("Clear", role: .destructive) {
                                    tokenDraft = ""
                                    controller.updateToken("")
                                }
                                .font(.subheadline)
                            }
                        }

                        TextField("Discord Application ID (Optional)", text: $settings.applicationID)
                            .keyboardType(.numberPad)
                    }

                    Button {
                        onOpenSetup()
                    } label: {
                        Label(settings.discordConnectionMode == .webhook ? "How to create a Discord Webhook" : "How to find your token & App ID", systemImage: "info.circle")
                    }
                } header: {
                    Text("Discord Connection")
                } footer: {
                    if settings.discordConnectionMode == .webhook {
                        Text("100% ToS-compliant and requires no personal user token. iPresence edits a single Now Playing embed in your chosen channel instead of spamming new messages.")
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

                    if settings.discordConnectionMode == .gateway {
                        Picker("Account Status", selection: $settings.discordStatus) {
                            ForEach(DiscordUserStatus.allCases) { status in
                                Text(status.displayName).tag(status)
                            }
                        }
                    }

                    Toggle("Show Progress Bar", isOn: $settings.showTimestamps)
                    Toggle("Fetch Album Artwork", isOn: $settings.showAlbumArtwork)
                    Toggle("Clear When Paused", isOn: $settings.clearWhenPaused)

                    if settings.discordConnectionMode == .gateway {
                        TextField("Fallback Asset Key (Optional)", text: $settings.defaultLargeImageKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                .onChange(of: settings.presenceNameStyle) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.stateFormatStyle) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.discordStatus) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.showTimestamps) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.showAlbumArtwork) { _, _ in controller.pushCurrentPresence() }
                .onChange(of: settings.clearWhenPaused) { _, _ in controller.pushCurrentPresence() }

                Section {
                    if settings.discordConnectionMode == .gateway {
                        Toggle("Keep Mobile Push Notifications", isOn: $settings.keepMobileNotifications)
                            .onChange(of: settings.keepMobileNotifications) { _, _ in
                                controller.pushCurrentPresence()
                            }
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
                    if settings.discordConnectionMode == .gateway {
                        Text("Keep Mobile Push Notifications sends afk: true so Discord keeps delivering phone alerts while your Rich Presence stays visible. Tip: setting Account Status to Idle makes push notifications even more reliable. Background Keep-Alive uses a silent audio loop mixed with Apple Music (.mixWithOthers).")
                    } else {
                        Text("Background Keep-Alive uses a silent audio loop mixed with Apple Music (.mixWithOthers) so track changes keep updating while your phone is locked.")
                    }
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
                    Text("Scrobbling — ListenBrainz (Free)")
                } footer: {
                    Text("100% free, no API key or paid plan required. Grab your User Token from listenbrainz.org/settings/. You can also link Last.fm inside ListenBrainz settings to mirror scrobbles there automatically.")
                }

                Section {
                    Toggle("Enable \(controller.lastFM.activeEndpoint.rawValue) Scrobbling", isOn: $settings.lastFMEnabled)

                    Picker("Service", selection: $lastFM.activeEndpoint) {
                        ForEach(ScrobbleEndpoint.allCases) { endpoint in
                            Text(endpoint.rawValue).tag(endpoint)
                        }
                    }
                    .disabled(controller.lastFM.isSignedIn)

                    if controller.lastFM.isSignedIn {
                        LabeledContent("Account", value: controller.lastFM.username.isEmpty ? "Connected" : "@\(controller.lastFM.username)")
                        LabeledContent("Session Scrobbles", value: "\(controller.lastFM.sessionScrobbleCount)")
                        if controller.lastFM.pendingQueueCount > 0 {
                            LabeledContent("Offline Queue", value: "\(controller.lastFM.pendingQueueCount)")
                        }
                        if let lastTitle = controller.lastFM.lastScrobbledTrackTitle {
                            LabeledContent("Last Scrobbled", value: lastTitle)
                        }
                        Button("Sign Out", role: .destructive) {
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

                        if let error = controller.lastFM.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        Button {
                            Task {
                                if let authURL = await controller.lastFM.beginWebAuth(apiKey: lastFMAPIKey, sharedSecret: lastFMSecret) {
                                    openURL(authURL)
                                }
                            }
                        } label: {
                            if controller.lastFM.isAuthenticating {
                                ProgressView()
                            } else {
                                Label("Open Authorization Page", systemImage: "safari")
                            }
                        }
                        .disabled(controller.lastFM.isAuthenticating || lastFMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || lastFMSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if controller.lastFM.pendingWebAuthToken != nil {
                            Button {
                                Task {
                                    let ok = await controller.lastFM.completeWebAuth()
                                    if ok {
                                        settings.lastFMUsername = controller.lastFM.username
                                        settings.lastFMEnabled = true
                                    }
                                }
                            } label: {
                                Label("Complete Sign-In", systemImage: "checkmark.circle")
                            }
                            .disabled(controller.lastFM.isAuthenticating)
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
                                Text("Sign In with Password")
                            }
                            .disabled(controller.lastFM.isAuthenticating)
                        }
                    }
                } header: {
                    Text("Scrobbling — Last.fm / Libre.fm")
                } footer: {
                    Text("Libre.fm is always free. On Last.fm, free listener accounts can still scrobble and existing API keys stay active, while creating a new API key requires Pro (as of Dec 2026). Web Auth approves access in your browser without entering your password.")
                }

                Section("About") {
                    LabeledContent("Version", value: "1.0.0")
                    LabeledContent("Target OS", value: "iOS 18+")
                    LabeledContent("Provisioning", value: "Free Apple ID / Sideload")
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                if tokenDraft.isEmpty, let existing = KeychainHelper.loadToken() {
                    tokenDraft = existing
                }
                if webhookDraft.isEmpty, let existingWebhook = KeychainHelper.loadString(account: KeychainHelper.discordWebhookURLAccount) {
                    webhookDraft = existingWebhook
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
