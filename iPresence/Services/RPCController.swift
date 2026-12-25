import Foundation
import Observation
import Security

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

    private(set) var tokenSaveError: String?

    /// Backed by the observable in-memory cache so SwiftUI refreshes as soon as a
    /// token is saved or cleared. The cache is loaded from the Keychain in `init`.
    var hasSavedToken: Bool {
        !tokenCache.isEmpty
    }

    private var tokenCache: String = ""
    private var presenceTask: Task<Void, Never>?
    private var presenceDebounceTask: Task<Void, Never>?
    private var lastWarnedApplicationID: String?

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

    @discardableResult
    func updateToken(_ newToken: String) -> Bool {
        let trimmed = KeychainHelper.sanitizeToken(newToken)
        tokenCache = trimmed

        if trimmed.isEmpty {
            KeychainHelper.deleteToken()
            tokenSaveError = nil
            Logger.shared.info("Security", "Discord token removed from Keychain")
            return true
        }

        let status = KeychainHelper.saveTokenReportingStatus(trimmed)
        guard status == errSecSuccess else {
            tokenSaveError = "Keychain rejected the token (error \(status)), so it won't persist after you close the app. You can still connect for this session."
            Logger.shared.warn("Security", "Failed to save Discord token to Keychain (OSStatus \(status)); keeping it for this session only")
            return false
        }

        tokenSaveError = nil
        Logger.shared.success("Security", "Discord token saved securely to Keychain")
        return true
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

    /// Coalesces rapid setting edits (for example typing an Application ID) into a
    /// single presence refresh so the new value takes effect without waiting for
    /// the next track change.
    func schedulePresenceRefresh(after delay: Double = 0.6) {
        presenceDebounceTask?.cancel()
        presenceDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pushCurrentPresence()
        }
    }

    var isApplicationIDValid: Bool {
        let raw = settings.applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return true }
        return normalizeApplicationID(raw) != nil
    }

    private var validApplicationID: String? {
        normalizeApplicationID(settings.applicationID)
    }

    private func normalizeApplicationID(_ raw: String) -> String? {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...21).contains(id.count), id.allSatisfy(\.isNumber) else { return nil }
        return id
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

            let appID = self.validApplicationID
            let rawAppID = self.settings.applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawAppID.isEmpty && appID == nil && self.lastWarnedApplicationID != rawAppID {
                self.lastWarnedApplicationID = rawAppID
                Logger.shared.warn("Artwork", "Ignoring invalid Discord Application ID \"\(rawAppID)\" \u{2014} it should be the numeric ID from the Developer Portal")
            }

            var largeImageKey: String?
            if self.settings.showAlbumArtwork,
               let artURL,
               let appID,
               !self.tokenCache.isEmpty {
                largeImageKey = await self.artworkService.resolveDiscordExternalAsset(
                    imageURL: artURL,
                    applicationID: appID,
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
                applicationID: appID,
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
