import Foundation
import Combine
import UserNotifications

@MainActor
final class RPCController: ObservableObject {
    let settings = AppSettings()
    let musicMonitor = MusicMonitor()
    let socialSDK = DiscordSocialSDKService()
    let keepAlive = KeepAliveService()
    let lastFM = LastFMService()
    let listenBrainz = ListenBrainzService()
    private let artworkService = ArtworkService()

    var hasRequiredCredentials: Bool {
        socialSDK.isAuthenticated
    }

    var isConnected: Bool {
        socialSDK.isConnected
    }

    var isActivelyConnecting: Bool {
        socialSDK.isConnecting
    }

    private var presenceTask: Task<Void, Never>?
    private var lastReminderAt: Date?
    private let reminderCooldown: TimeInterval = 600 // 10 minutes
    @Published private(set) var notificationPermissionStatus: UNAuthorizationStatus = .notDetermined

    init() {
        KeychainHelper.purgeLegacyDiscordCredentials()
        lastFM.restoreUsername(settings.lastFMUsername)
        socialSDK.refreshUserInfoIfNeeded()

        musicMonitor.onTrackUpdate = { [weak self] track in
            self?.handleTrackUpdate(track)
        }

        musicMonitor.onTick = { [weak self] track in
            guard let self else { return }
            self.lastFM.handleTrackSnapshot(track, enabled: self.settings.lastFMEnabled)
            self.listenBrainz.handleTrackSnapshot(track, enabled: self.settings.listenBrainzEnabled)
        }

        socialSDK.onReady = { [weak self] in
            guard let self else { return }
            self.pushCurrentPresence()
            self.flushScrobbleQueuesIfNeeded()
        }

        musicMonitor.startMonitoring()
        refreshNotificationPermissionStatus()

        if settings.autoConnect && hasRequiredCredentials {
            connect()
        }
    }

    func refreshNotificationPermissionStatus() {
        Task { [weak self] in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            self?.notificationPermissionStatus = settings.authorizationStatus
        }
    }

    func requestNotificationPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            refreshNotificationPermissionStatus()
            return granted
        } catch {
            Logger.shared.warn("Alerts", "Notification permission error: \(error.localizedDescription)")
            return false
        }
    }

    private func sendPlaybackReminderIfNeeded(for track: TrackInfo) {
        guard settings.playbackRemindersEnabled,
              track.status == .playing,
              !isConnected,
              !isActivelyConnecting else { return }

        if let lastReminderAt, Date().timeIntervalSince(lastReminderAt) < reminderCooldown {
            return
        }

        let title = track.title.isEmpty ? "Apple Music is Playing" : "Playing \(track.title)"
        let body = socialSDK.isAuthenticated
            ? "Tap to turn on iPresence and share it on Discord."
            : "Open iPresence to sign in with Discord and share what you're listening to."

        Task { [weak self] in
            let center = UNUserNotificationCenter.current()
            let notifSettings = await center.notificationSettings()
            guard notifSettings.authorizationStatus == .authorized || notifSettings.authorizationStatus == .provisional else {
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: "ipresence.playback.reminder",
                content: content,
                trigger: nil
            )
            do {
                try await center.add(request)
                self?.lastReminderAt = Date()
            } catch {
                Logger.shared.warn("Alerts", "Couldn't send reminder: \(error.localizedDescription)")
            }
        }
    }

    func connect() {
        guard socialSDK.isAuthenticated else {
            Logger.shared.warn("Discord", "Sign in with Discord in Settings before connecting")
            return
        }
        if settings.keepAliveEnabled {
            keepAlive.start()
        }
        musicMonitor.startMonitoring()
        socialSDK.connect()
        if socialSDK.isReady {
            pushCurrentPresence()
        }
        flushScrobbleQueuesIfNeeded()
    }

    func disconnect() {
        presenceTask?.cancel()
        presenceTask = nil
        socialSDK.disconnect()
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
                if self.socialSDK.isConnected {
                    self.socialSDK.updatePresence(
                        track: nil,
                        artworkURL: nil,
                        presenceName: "Apple Music",
                        stateLine: "",
                        showTimestamps: self.settings.showTimestamps,
                        clearWhenPaused: self.settings.clearWhenPaused
                    )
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

            // Look up Apple Music animated motion cover for the in-app preview (non-blocking)
            if self.settings.showAlbumArtwork && self.settings.showAnimatedArtwork && track.animatedArtworkURL == nil {
                let trackCopy = track
                Task { [weak self] in
                    guard let self else { return }
                    if let motionURL = await self.artworkService.fetchAnimatedArtworkURL(for: trackCopy) {
                        self.musicMonitor.attachAnimatedArtworkURL(motionURL, forPersistentID: trackCopy.persistentID)
                    }
                }
            }

            guard !Task.isCancelled else { return }

            if !self.socialSDK.isConnected {
                self.sendPlaybackReminderIfNeeded(for: track)
                return
            }

            self.socialSDK.updatePresence(
                track: track,
                artworkURL: self.settings.showAlbumArtwork ? artURL : nil,
                presenceName: self.settings.resolvedPresenceName(for: track),
                stateLine: self.settings.resolvedState(for: track),
                showTimestamps: self.settings.showTimestamps,
                clearWhenPaused: self.settings.clearWhenPaused
            )
        }
    }
}