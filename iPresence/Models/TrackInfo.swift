import Foundation
import UIKit

enum PlaybackStatus: String, Sendable, Equatable {
    case playing
    case paused
    case stopped
    case unknown

    var label: String {
        switch self {
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .stopped: return "Stopped"
        case .unknown: return "Idle"
        }
    }
}

struct TrackInfo: Equatable, Sendable {
    let persistentID: UInt64
    let playbackStoreID: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let playbackTime: TimeInterval
    let status: PlaybackStatus
    let capturedAt: Date
    var artworkURL: URL?
    var animatedArtworkURL: URL?

    var cacheKey: String {
        if !playbackStoreID.isEmpty && playbackStoreID != "0" {
            return "store:\(playbackStoreID)"
        }
        return "meta:\(artist.lowercased())|\(album.lowercased())|\(title.lowercased())"
    }

    /// True if two snapshots represent the same song and play/pause state
    /// without a significant seek jump.
    func isEquivalentPresence(to other: TrackInfo, seekTolerance: TimeInterval = 3.5) -> Bool {
        guard persistentID == other.persistentID,
              playbackStoreID == other.playbackStoreID,
              title == other.title,
              artist == other.artist,
              album == other.album,
              status == other.status,
              artworkURL == other.artworkURL else {
            return false
        }

        guard status == .playing else {
            return true
        }

        let elapsed = other.capturedAt.timeIntervalSince(capturedAt)
        let expectedTime = playbackTime + elapsed
        return abs(expectedTime - other.playbackTime) < seekTolerance
    }

    /// Epoch timestamps (in milliseconds) for Discord's live progress bar.
    var discordTimestamps: (start: Int64, end: Int64)? {
        guard status == .playing, duration > 0 else { return nil }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let elapsedMs = Int64(max(0, playbackTime) * 1000)
        let durationMs = Int64(duration * 1000)
        let startMs = nowMs - elapsedMs
        let endMs = startMs + durationMs
        return (startMs, endMs)
    }

    static func formattedTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
