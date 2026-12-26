import Foundation
import MediaPlayer
import Combine
import UIKit

@MainActor
final class MusicMonitor: ObservableObject {
    @Published private(set) var authorizationStatus: MPMediaLibraryAuthorizationStatus = MPMediaLibrary.authorizationStatus()
    @Published private(set) var currentTrack: TrackInfo?
    @Published private(set) var localArtworkImage: UIImage?
    @Published private(set) var isMonitoring = false

    var onTrackUpdate: ((TrackInfo?) -> Void)?
    var onTick: ((TrackInfo?) -> Void)?

    private let player = MPMusicPlayerController.systemMusicPlayer
    private var pollTimer: Timer?
    private var observersRegistered = false
    private var lastArtworkPersistentID: UInt64?

    func requestAuthorization() async -> Bool {
        let status = await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
        authorizationStatus = status
        let granted = (status == .authorized)
        if granted {
            Logger.shared.success("Music", "Apple Music permission granted")
            refreshNowPlaying(notify: true)
        } else {
            Logger.shared.warn("Music", "Apple Music permission denied (status \(status.rawValue))")
        }
        return granted
    }

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        if !observersRegistered {
            player.beginGeneratingPlaybackNotifications()
            let nc = NotificationCenter.default
            nc.addObserver(
                self,
                selector: #selector(handlePlaybackChange),
                name: .MPMusicPlayerControllerNowPlayingItemDidChange,
                object: player
            )
            nc.addObserver(
                self,
                selector: #selector(handlePlaybackChange),
                name: .MPMusicPlayerControllerPlaybackStateDidChange,
                object: player
            )
            observersRegistered = true
        }

        // Light fallback timer to detect seeks or missed background notifications.
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNowPlaying(notify: true)
            }
        }
        RunLoop.main.add(pollTimer!, forMode: .common)

        Logger.shared.info("Music", "Started monitoring system Apple Music player")
        refreshNowPlaying(notify: true)
    }

    func stopMonitoring() {
        guard isMonitoring else { return }
        isMonitoring = false

        pollTimer?.invalidate()
        pollTimer = nil

        if observersRegistered {
            NotificationCenter.default.removeObserver(self, name: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player)
            NotificationCenter.default.removeObserver(self, name: .MPMusicPlayerControllerPlaybackStateDidChange, object: player)
            player.endGeneratingPlaybackNotifications()
            observersRegistered = false
        }

        Logger.shared.info("Music", "Stopped monitoring Apple Music")
    }

    @objc private func handlePlaybackChange() {
        Task { @MainActor in
            refreshNowPlaying(notify: true)
        }
    }

    func refreshNowPlaying(notify: Bool) {
        guard let item = player.nowPlayingItem else {
            if currentTrack != nil {
                currentTrack = nil
                localArtworkImage = nil
                lastArtworkPersistentID = nil
                if notify { onTrackUpdate?(nil) }
            }
            onTick?(nil)
            return
        }

        let mappedStatus: PlaybackStatus
        switch player.playbackState {
        case .playing:
            mappedStatus = .playing
        case .paused:
            mappedStatus = .paused
        case .stopped, .interrupted:
            mappedStatus = .stopped
        default:
            mappedStatus = .unknown
        }

        let pid = item.persistentID
        let rawStoreID = item.playbackStoreID.trimmingCharacters(in: .whitespacesAndNewlines)
        let storeID = rawStoreID == "0" ? "" : rawStoreID
        let snapshot = TrackInfo(
            persistentID: pid,
            playbackStoreID: storeID,
            title: item.title ?? "Unknown Title",
            artist: item.artist ?? "Unknown Artist",
            album: item.albumTitle ?? "",
            duration: item.playbackDuration,
            playbackTime: max(0, player.currentPlaybackTime),
            status: mappedStatus,
            capturedAt: Date(),
            artworkURL: currentTrack?.persistentID == pid ? currentTrack?.artworkURL : nil
        )

        // Retry lazy-loaded Apple Music artwork on subsequent ticks if it was nil on first snapshot.
        if lastArtworkPersistentID != pid || localArtworkImage == nil {
            lastArtworkPersistentID = pid
            localArtworkImage = item.artwork?.image(at: CGSize(width: 512, height: 512))
        }

        let previous = currentTrack
        currentTrack = snapshot
        onTick?(snapshot)

        if notify {
            if let previous, previous.isEquivalentPresence(to: snapshot) {
                return
            }
            onTrackUpdate?(snapshot)
        }
    }

    func attachArtworkURL(_ url: URL, forPersistentID persistentID: UInt64) {
        guard var track = currentTrack, track.persistentID == persistentID else { return }
        if track.artworkURL != url {
            track.artworkURL = url
            currentTrack = track
        }
    }

    func attachAnimatedArtworkURL(_ url: URL, forPersistentID persistentID: UInt64) {
        guard var track = currentTrack, track.persistentID == persistentID else { return }
        if track.animatedArtworkURL != url {
            track.animatedArtworkURL = url
            currentTrack = track
        }
    }
}
