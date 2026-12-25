import Foundation
import Observation

@Observable
@MainActor
final class RPCController {
    let settings = AppSettings()
    let musicMonitor = MusicMonitor()
    let gateway = DiscordGateway()
    let keepAlive = KeepAliveService()
    let lastFM = LastFMService()
    let listenBrainz = ListenBrainzService()
    private let artworkService = ArtworkService()

    var hasSavedToken: Bool {
        !(KeychainHelper.loadToken() ?? "").isEmpty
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
            self?.pushCurrentPresence()
        }

        musicMonitor.startMonitoring()

        if settings.autoConnect && !tokenCache.isEmpty {
            connect()
        }
    }

    func updateToken(_ newToken: String) {
        let trimmed = KeychainHelper.sanitizeToken(newToken)
        KeychainHelper.saveToken(trimmed)
        tokenCache = trimmed
        Logger.shared.info("Security", trimmed.isEmpty ? "Discord token removed from Keychain" : "Discord token saved securely to Keychain")
    }

    func connect() {
        guard !tokenCache.isEmpty else {
            Logger.shared.warn("RPC", "Add your Discord token in Settings before connecting")
            return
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

    func disconnect() {
        presenceTask?.cancel()
        presenceTask = nil
        gateway.disconnect()
        keepAlive.stop()
    }

    func toggleConnection() {
        switch gateway.connectionState {
        case .disconnected, .failed:
            connect()
        case .connecting, .connected, .reconnecting:
            disconnect()
        }
    }

    func syncKeepAliveSetting() {
        if gateway.connectionState.isConnected || isActivelyConnecting {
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
        switch gateway.connectionState {
        case .connecting, .reconnecting: return true
        default: return false
        }
    }

    func handleSceneBecameActive() {
        musicMonitor.refreshNowPlaying(notify: true)
    }

    func pushCurrentPresence() {
        handleTrackUpdate(musicMonitor.currentTrack)
    }

    private func handleTrackUpdate(_ track: TrackInfo?) {
        presenceTask?.cancel()

        presenceTask = Task { [weak self] in
            guard let self else { return }

            guard let track else {
                if self.gateway.connectionState.isConnected {
                    self.gateway.updatePresence(nil)
                }
                return
            }

            // Look up album artwork from iTunes Search API if enabled
            var artURL = track.artworkURL
            if self.settings.showAlbumArtwork && artURL == nil {
                artURL = await self.artworkService.fetchArtworkURL(for: track)
                if let artURL, !Task.isCancelled {
                    self.musicMonitor.attachArtworkURL(artURL, forPersistentID: track.persistentID)
                }
            }

            guard !Task.isCancelled, self.gateway.connectionState.isConnected else { return }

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
