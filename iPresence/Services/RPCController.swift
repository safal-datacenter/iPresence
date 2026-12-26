import Foundation
import Observation

@Observable
@MainActor
final class RPCController {
    let settings = AppSettings()
    let musicMonitor = MusicMonitor()
    let gateway = DiscordGateway()
    let webhook = DiscordWebhookService()
    let keepAlive = KeepAliveService()
    let lastFM = LastFMService()
    let listenBrainz = ListenBrainzService()
    private let artworkService = ArtworkService()

    var hasSavedToken: Bool {
        !(KeychainHelper.loadToken() ?? "").isEmpty
    }

    var hasRequiredCredentials: Bool {
        switch settings.discordConnectionMode {
        case .webhook: return webhook.hasSavedWebhook
        case .gateway: return hasSavedToken
        }
    }

    var isConnected: Bool {
        switch settings.discordConnectionMode {
        case .webhook: return webhook.isActive
        case .gateway: return gateway.connectionState.isConnected
        }
    }

    private var tokenCache: String = ""
    private var presenceTask: Task<Void, Never>?

    init() {
        tokenCache = KeychainHelper.loadToken() ?? ""
        lastFM.restoreUsername(settings.lastFMUsername)

        musicMonitor.onTrackUpdate = { [weak self] track in
            self?.handleTrackUpdate(track)
        }

        musicMonitor.onTick = { [weak self] track in
            guard let self else { return }
            self.lastFM.handleTrackSnapshot(track, enabled: self.settings.lastFMEnabled)
            self.listenBrainz.handleTrackSnapshot(track, enabled: self.settings.listenBrainzEnabled)
        }

        gateway.onReady = { [weak self] in
            guard let self else { return }
            self.pushCurrentPresence()
            self.flushScrobbleQueuesIfNeeded()
        }

        musicMonitor.startMonitoring()

        if settings.autoConnect && hasRequiredCredentials {
            connect()
        }
    }

    func updateToken(_ newToken: String) {
        let trimmed = KeychainHelper.sanitizeToken(newToken)
        KeychainHelper.saveToken(trimmed)
        tokenCache = trimmed
        Logger.shared.info("Security", trimmed.isEmpty ? "Discord token removed from Keychain" : "Discord token saved securely to Keychain")
    }

    func switchConnectionMode(to newMode: DiscordConnectionMode) {
        guard settings.discordConnectionMode != newMode else { return }
        let wasActive = isConnected || isActivelyConnecting
        disconnect()
        settings.discordConnectionMode = newMode
        Logger.shared.info("RPC", "Switched Discord mode to \(newMode.displayName)")
        if wasActive && hasRequiredCredentials {
            connect()
        }
    }

    func connect() {
        switch settings.discordConnectionMode {
        case .webhook:
            guard webhook.hasSavedWebhook else {
                Logger.shared.warn("Webhook", "Add a valid Discord Webhook URL in Settings before connecting")
                return
            }
            if gateway.connectionState.isConnected || isActivelyConnecting {
                gateway.disconnect()
            }
            if settings.keepAliveEnabled {
                keepAlive.start()
            }
            musicMonitor.startMonitoring()
            webhook.start()
            pushCurrentPresence()
            flushScrobbleQueuesIfNeeded()

        case .gateway:
            guard !tokenCache.isEmpty else {
                Logger.shared.warn("RPC", "Add your Discord token in Settings before connecting")
                return
            }
            if webhook.isActive {
                webhook.stop(clearMessage: true)
            }
            if settings.keepAliveEnabled {
                keepAlive.start()
            }
            musicMonitor.startMonitoring()
            gateway.connect(
                token: tokenCache,
                status: settings.discordStatus.rawValue,
                afk: settings.keepMobileNotifications
            )
        }
    }

    func disconnect() {
        presenceTask?.cancel()
        presenceTask = nil
        gateway.disconnect()
        webhook.stop(clearMessage: true)
        keepAlive.stop()
    }

    func toggleConnection() {
        if isConnected || isActivelyConnecting {
            disconnect()
        } else {
            connect()
        }
    }

    func syncKeepAliveSetting() {
        if isConnected || isActivelyConnecting {
            if settings.keepAliveEnabled {
                keepAlive.start()
            } else {
                keepAlive.stop()
            }
        }
    }

    func clearArtworkCache() {
        Task {
            await artworkService.clearCache()
            Logger.shared.info("Artwork", "Cleared artwork cache")
            pushCurrentPresence()
        }
    }

    var isActivelyConnecting: Bool {
        guard settings.discordConnectionMode == .gateway else { return false }
        switch gateway.connectionState {
        case .connecting, .reconnecting: return true
        default: return false
        }
    }

    func handleSceneBecameActive() {
        musicMonitor.refreshNowPlaying(notify: true)
        flushScrobbleQueuesIfNeeded()
    }

    func pushCurrentPresence() {
        handleTrackUpdate(musicMonitor.currentTrack)
    }

    private func flushScrobbleQueuesIfNeeded() {
        if settings.lastFMEnabled && lastFM.isSignedIn && lastFM.pendingQueueCount > 0 {
            Task { [weak self] in
                await self?.lastFM.flushPendingQueue()
            }
        }
    }

    private func handleTrackUpdate(_ track: TrackInfo?) {
        presenceTask?.cancel()

        presenceTask = Task { [weak self] in
            guard let self else { return }

            guard let track else {
                switch self.settings.discordConnectionMode {
                case .webhook:
                    if self.webhook.isActive {
                        self.webhook.updatePresence(track: nil, artworkURL: nil, presenceName: "Apple Music", stateLine: "", clearWhenPaused: self.settings.clearWhenPaused)
                    }
                case .gateway:
                    if self.gateway.connectionState.isConnected {
                        self.gateway.updatePresence(nil)
                    }
                }
                return
            }

            // Look up high-res album artwork via 3-tier pipeline (iTunes ID → iTunes Search → Deezer)
            var artURL = track.artworkURL
            if self.settings.showAlbumArtwork && artURL == nil {
                artURL = await self.artworkService.fetchArtworkURL(for: track)
                if let artURL, !Task.isCancelled {
                    self.musicMonitor.attachArtworkURL(artURL, forPersistentID: track.persistentID)
                }
            }

            guard !Task.isCancelled else { return }

            switch self.settings.discordConnectionMode {
            case .webhook:
                guard self.webhook.isActive else { return }
                self.webhook.updatePresence(
                    track: track,
                    artworkURL: self.settings.showAlbumArtwork ? artURL : nil,
                    presenceName: self.settings.resolvedPresenceName(for: track),
                    stateLine: self.settings.resolvedState(for: track),
                    clearWhenPaused: self.settings.clearWhenPaused
                )
                return

            case .gateway:
                guard self.gateway.connectionState.isConnected else { return }

                if track.status != .playing && self.settings.clearWhenPaused {
                    self.gateway.updatePresence(nil)
                    return
                }

                var largeImageKey: String?
                if self.settings.showAlbumArtwork,
                   let artURL,
                   !self.settings.applicationID.isEmpty,
                   !self.tokenCache.isEmpty {
                    largeImageKey = await self.artworkService.resolveDiscordExternalAsset(
                        imageURL: artURL,
                        applicationID: self.settings.applicationID,
                        token: self.tokenCache
                    )
                }

                if largeImageKey == nil && !self.settings.defaultLargeImageKey.isEmpty {
                    largeImageKey = self.settings.defaultLargeImageKey
                }

                let timestamps = self.settings.showTimestamps ? track.discordTimestamps : nil

                let payload = DiscordPresencePayload(
                    status: self.settings.discordStatus.rawValue,
                    afk: self.settings.keepMobileNotifications,
                    applicationID: self.settings.applicationID.isEmpty ? nil : self.settings.applicationID,
                    name: self.settings.resolvedPresenceName(for: track),
                    details: track.title,
                    state: self.settings.resolvedState(for: track),
                    largeImage: largeImageKey,
                    largeText: track.album.isEmpty ? track.title : track.album,
                    startTimestampMs: timestamps?.start,
                    endTimestampMs: timestamps?.end
                )

                guard !Task.isCancelled else { return }
                self.gateway.updatePresence(payload)
            }
        }
    }
}
