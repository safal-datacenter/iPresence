import Foundation
import Observation
import Security

/// Free, open-source scrobbling via ListenBrainz (`api.listenbrainz.org`).
/// Requires only a free user token - no API key, shared secret, or paid plan.
@Observable
@MainActor
final class ListenBrainzService {
    private(set) var hasToken = false
    private(set) var verifiedUsername: String?
    private(set) var isValidating = false
    private(set) var lastError: String?
    private(set) var sessionListenCount = 0
    private(set) var pendingQueueCount = 0
    private(set) var lastSubmittedTitle: String?

    private let submitURL = URL(string: "https://api.listenbrainz.org/1/submit-listens")!
    private let validateURL = URL(string: "https://api.listenbrainz.org/1/validate-token")!

    private var userToken: String = ""

    private struct PendingListen: Sendable {
        let artist: String
        let track: String
        let album: String
        let durationMs: Int
        let listenedAt: Int
    }

    private struct ValidateTokenResponse: Decodable {
        let valid: Bool
        let user_name: String?
        let message: String?
    }

    private var activePersistentID: UInt64?
    private var activeStartedAt: Int = 0
    private var activeAccumulatedSeconds: TimeInterval = 0
    private var lastTickDate: Date?
    private var lastTickWasPlaying = false
    private var didSendNowPlayingForCurrent = false
    private var didSubmitCurrent = false
    private var activeTrackSnapshot: TrackInfo?
    private var pendingQueue: [PendingListen] = []
    private let maxQueueSize = 50

    init() {
        userToken = KeychainHelper.loadString(account: KeychainHelper.listenBrainzTokenAccount) ?? ""
        hasToken = !userToken.isEmpty
    }

    func saveAndValidateToken(_ rawToken: String) async -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearToken()
            return false
        }

        isValidating = true
        lastError = nil
        defer { isValidating = false }

        do {
            var request = URLRequest(url: validateURL, timeoutInterval: 10)
            request.setValue("Token \(trimmed)", forHTTPHeaderField: "Authorization")
            request.setValue("iPresence-iOS/1.0", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                lastError = "Unable to validate token right now."
                Logger.shared.warn("ListenBrainz", "Token validation HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
                return false
            }

            let decoded = try JSONDecoder().decode(ValidateTokenResponse.self, from: data)
            guard decoded.valid else {
                lastError = decoded.message ?? "Invalid ListenBrainz token."
                Logger.shared.error("ListenBrainz", "Invalid user token")
                return false
            }

            let saveStatus = KeychainHelper.saveStringReportingStatus(trimmed, account: KeychainHelper.listenBrainzTokenAccount)
            guard saveStatus == errSecSuccess else {
                lastError = "Token is valid but could not be saved to the Keychain (error \(saveStatus))."
                Logger.shared.error("ListenBrainz", "Keychain save failed (OSStatus \(saveStatus))")
                return false
            }
            userToken = trimmed
            hasToken = true
            verifiedUsername = decoded.user_name
            lastError = nil
            Logger.shared.success("ListenBrainz", "Connected as \(decoded.user_name ?? "user")")
            return true
        } catch {
            lastError = error.localizedDescription
            Logger.shared.warn("ListenBrainz", "Validation failed: \(error.localizedDescription)")
            return false
        }
    }

    func clearToken() {
        KeychainHelper.deleteString(account: KeychainHelper.listenBrainzTokenAccount)
        userToken = ""
        hasToken = false
        verifiedUsername = nil
        lastError = nil
        resetActiveTrack()
        pendingQueue.removeAll()
        pendingQueueCount = 0
        Logger.shared.info("ListenBrainz", "Token cleared")
    }

    func handleTrackSnapshot(_ track: TrackInfo?, enabled: Bool) {
        guard enabled, hasToken else {
            lastTickDate = nil
            lastTickWasPlaying = false
            return
        }

        let now = Date()

        guard let track else {
            finalizeTick(now: now)
            lastTickDate = nil
            lastTickWasPlaying = false
            return
        }

        let isNewTrack = activePersistentID != track.persistentID
        let isReplay = !isNewTrack
            && didSubmitCurrent
            && track.status == .playing
            && track.playbackTime < 5.0
            && (activeTrackSnapshot?.playbackTime ?? 0) > 20.0

        if isNewTrack || isReplay {
            activePersistentID = track.persistentID
            activeStartedAt = Int(now.timeIntervalSince1970)
            activeAccumulatedSeconds = 0
            didSendNowPlayingForCurrent = false
            didSubmitCurrent = false
            lastTickDate = track.status == .playing ? now : nil
            lastTickWasPlaying = (track.status == .playing)
            activeTrackSnapshot = track
        } else {
            finalizeTick(now: now)
            lastTickDate = track.status == .playing ? now : nil
            lastTickWasPlaying = (track.status == .playing)
            activeTrackSnapshot = track
        }

        if track.status == .playing && !didSendNowPlayingForCurrent && !track.artist.isEmpty && !track.title.isEmpty {
            didSendNowPlayingForCurrent = true
            Task { [weak self] in
                await self?.sendPlayingNow(for: track)
            }
        }

        if !didSubmitCurrent && track.duration >= 30 && !track.artist.isEmpty && !track.title.isEmpty {
            let threshold = min(track.duration * 0.5, 240.0)
            if activeAccumulatedSeconds >= threshold {
                didSubmitCurrent = true
                let listen = PendingListen(
                    artist: track.artist,
                    track: track.title,
                    album: track.album,
                    durationMs: Int((track.duration * 1000).rounded()),
                    listenedAt: activeStartedAt
                )
                Task { [weak self] in
                    await self?.submitListen(listen)
                }
            }
        }
    }

    private func finalizeTick(now: Date) {
        if lastTickWasPlaying, let last = lastTickDate {
            let delta = now.timeIntervalSince(last)
            if delta > 0 && delta < 30 {
                activeAccumulatedSeconds += delta
            }
        }
    }

    private func resetActiveTrack() {
        activePersistentID = nil
        activeStartedAt = 0
        activeAccumulatedSeconds = 0
        lastTickDate = nil
        lastTickWasPlaying = false
        didSendNowPlayingForCurrent = false
        didSubmitCurrent = false
        activeTrackSnapshot = nil
    }

    private func sendPlayingNow(for track: TrackInfo) async {
        var metadata: [String: Any] = [
            "artist_name": track.artist,
            "track_name": track.title
        ]
        if !track.album.isEmpty {
            metadata["release_name"] = track.album
        }
        if track.duration > 0 {
            metadata["additional_info"] = [
                "duration_ms": Int((track.duration * 1000).rounded()),
                "media_player": "Apple Music",
                "submission_client": "iPresence"
            ]
        }

        let body: [String: Any] = [
            "listen_type": "playing_now",
            "payload": [["track_metadata": metadata]]
        ]

        if await postJSON(body) {
            Logger.shared.info("ListenBrainz", "Playing Now: \(track.artist) \u{2014} \(track.title)")
        }
    }

    private func submitListen(_ listen: PendingListen) async {
        if await postSingleListen(listen) {
            sessionListenCount += 1
            lastSubmittedTitle = listen.track
            Logger.shared.success("ListenBrainz", "Scrobbled: \(listen.artist) \u{2014} \(listen.track)")
            await flushPendingQueue()
        } else {
            if pendingQueue.count >= maxQueueSize {
                pendingQueue.removeFirst()
            }
            pendingQueue.append(listen)
            pendingQueueCount = pendingQueue.count
            Logger.shared.warn("ListenBrainz", "Queued offline listen (\(pendingQueue.count) pending): \(listen.track)")
        }
    }

    private func flushPendingQueue() async {
        guard !pendingQueue.isEmpty else { return }
        var remaining: [PendingListen] = []
        for item in pendingQueue {
            if await postSingleListen(item) {
                sessionListenCount += 1
                lastSubmittedTitle = item.track
            } else {
                remaining.append(item)
            }
        }
        pendingQueue = remaining
        pendingQueueCount = remaining.count
    }

    private func postSingleListen(_ listen: PendingListen) async -> Bool {
        var metadata: [String: Any] = [
            "artist_name": listen.artist,
            "track_name": listen.track
        ]
        if !listen.album.isEmpty {
            metadata["release_name"] = listen.album
        }
        metadata["additional_info"] = [
            "duration_ms": listen.durationMs,
            "media_player": "Apple Music",
            "submission_client": "iPresence"
        ]

        let body: [String: Any] = [
            "listen_type": "single",
            "payload": [
                [
                    "listened_at": listen.listenedAt,
                    "track_metadata": metadata
                ]
            ]
        ]

        return await postJSON(body)
    }

    private func postJSON(_ object: [String: Any]) async -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return false }

        var request = URLRequest(url: submitURL, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("Token \(userToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("iPresence-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = data

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            if (200...299).contains(http.statusCode) {
                return true
            }
            Logger.shared.warn("ListenBrainz", "Submit failed HTTP \(http.statusCode)")
            return false
        } catch {
            Logger.shared.warn("ListenBrainz", "Network error: \(error.localizedDescription)")
            return false
        }
    }
}
