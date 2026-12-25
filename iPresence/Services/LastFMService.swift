import CryptoKit
import Foundation
import Observation

struct PendingScrobble: Sendable {
    let artist: String
    let track: String
    let album: String
    let duration: Int
    let startedAt: Int
}

@Observable
@MainActor
final class LastFMService {
    private(set) var isSignedIn = false
    private(set) var username: String = ""
    private(set) var isAuthenticating = false
    private(set) var lastError: String?
    private(set) var sessionScrobbleCount = 0
    private(set) var pendingQueueCount = 0
    private(set) var lastScrobbledTrackTitle: String?

    private let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!

    private var apiKey: String = ""
    private var sharedSecret: String = ""
    private var sessionKey: String = ""

    // Track state for accurate scrobble timing (50% or 4 min, whichever is shorter, min 30s track)
    private var activePersistentID: UInt64?
    private var activeStartedAt: Int = 0
    private var activeAccumulatedSeconds: TimeInterval = 0
    private var lastTickDate: Date?
    private var lastTickWasPlaying = false
    private var didSendNowPlayingForCurrent = false
    private var didScrobbleCurrent = false
    private var activeTrackSnapshot: TrackInfo?
    private var pendingQueue: [PendingScrobble] = []
    private let maxQueueSize = 50

    private struct MobileSessionResponse: Decodable {
        struct Session: Decodable {
            let name: String
            let key: String
        }
        let session: Session?
        let error: Int?
        let message: String?
    }

    private struct APIErrorResponse: Decodable {
        let error: Int?
        let message: String?
    }

    init() {
        apiKey = KeychainHelper.loadString(account: KeychainHelper.lastFMAPIKeyAccount) ?? ""
        sharedSecret = KeychainHelper.loadString(account: KeychainHelper.lastFMSecretAccount) ?? ""
        sessionKey = KeychainHelper.loadString(account: KeychainHelper.lastFMSessionKeyAccount) ?? ""
        isSignedIn = !apiKey.isEmpty && !sharedSecret.isEmpty && !sessionKey.isEmpty
    }

    func restoreUsername(_ savedUsername: String) {
        if isSignedIn && !savedUsername.isEmpty {
            username = savedUsername
        }
    }

    func signIn(
        apiKey rawKey: String,
        sharedSecret rawSecret: String,
        username rawUser: String,
        password: String
    ) async -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = rawUser.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !key.isEmpty, !secret.isEmpty, !user.isEmpty, !password.isEmpty else {
            lastError = "Fill in API Key, Shared Secret, username, and password."
            return false
        }

        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        let params: [String: String] = [
            "method": "auth.getMobileSession",
            "api_key": key,
            "username": user,
            "password": password
        ]

        guard let data = await sendSignedPost(params: params, sharedSecret: secret) else {
            return false
        }

        do {
            let decoded = try JSONDecoder().decode(MobileSessionResponse.self, from: data)
            if let session = decoded.session {
                KeychainHelper.saveString(key, account: KeychainHelper.lastFMAPIKeyAccount)
                KeychainHelper.saveString(secret, account: KeychainHelper.lastFMSecretAccount)
                KeychainHelper.saveString(session.key, account: KeychainHelper.lastFMSessionKeyAccount)

                apiKey = key
                sharedSecret = secret
                sessionKey = session.key
                username = session.name
                isSignedIn = true
                lastError = nil

                Logger.shared.success("Last.fm", "Signed in as \(session.name)")
                return true
            } else {
                let message = decoded.message ?? "Last.fm authentication failed (code \(decoded.error ?? -1))."
                lastError = message
                Logger.shared.error("Last.fm", message)
                return false
            }
        } catch {
            lastError = "Unexpected response from Last.fm."
            Logger.shared.error("Last.fm", "Decode failed: \(error.localizedDescription)")
            return false
        }
    }

    func signOut() {
        KeychainHelper.deleteString(account: KeychainHelper.lastFMSessionKeyAccount)
        sessionKey = ""
        username = ""
        isSignedIn = false
        lastError = nil
        resetActiveTrack()
        pendingQueue.removeAll()
        pendingQueueCount = 0
        Logger.shared.info("Last.fm", "Signed out")
    }

    func handleTrackSnapshot(_ track: TrackInfo?, enabled: Bool) {
        guard enabled, isSignedIn else {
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

        // Detect new track or replay from start
        let isNewTrack = activePersistentID != track.persistentID
        let isReplay = !isNewTrack
            && didScrobbleCurrent
            && track.status == .playing
            && track.playbackTime < 5.0
            && (activeTrackSnapshot?.playbackTime ?? 0) > 20.0

        if isNewTrack || isReplay {
            activePersistentID = track.persistentID
            activeStartedAt = Int(now.timeIntervalSince1970)
            activeAccumulatedSeconds = 0
            didSendNowPlayingForCurrent = false
            didScrobbleCurrent = false
            lastTickDate = track.status == .playing ? now : nil
            lastTickWasPlaying = (track.status == .playing)
            activeTrackSnapshot = track
        } else {
            finalizeTick(now: now)
            lastTickDate = track.status == .playing ? now : nil
            lastTickWasPlaying = (track.status == .playing)
            activeTrackSnapshot = track
        }

        // Send Now Playing when track starts
        if track.status == .playing && !didSendNowPlayingForCurrent && !track.artist.isEmpty && !track.title.isEmpty {
            didSendNowPlayingForCurrent = true
            Task { [weak self] in
                await self?.sendNowPlaying(for: track)
            }
        }

        // Check Last.fm scrobble threshold: >= 30s track, played >= min(duration/2, 240s)
        if !didScrobbleCurrent && track.duration >= 30 && !track.artist.isEmpty && !track.title.isEmpty {
            let threshold = min(track.duration * 0.5, 240.0)
            if activeAccumulatedSeconds >= threshold {
                didScrobbleCurrent = true
                let scrobble = PendingScrobble(
                    artist: track.artist,
                    track: track.title,
                    album: track.album,
                    duration: Int(track.duration.rounded()),
                    startedAt: activeStartedAt
                )
                Task { [weak self] in
                    await self?.submitScrobble(scrobble)
                }
            }
        }
    }

    private func finalizeTick(now: Date) {
        if lastTickWasPlaying, let last = lastTickDate {
            let delta = now.timeIntervalSince(last)
            // Ignore huge gaps (e.g. app suspended for hours)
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
        didScrobbleCurrent = false
        activeTrackSnapshot = nil
    }

    private func sendNowPlaying(for track: TrackInfo) async {
        var params: [String: String] = [
            "method": "track.updateNowPlaying",
            "api_key": apiKey,
            "sk": sessionKey,
            "artist": track.artist,
            "track": track.title
        ]
        if !track.album.isEmpty {
            params["album"] = track.album
        }
        if track.duration > 0 {
            params["duration"] = String(Int(track.duration.rounded()))
        }

        guard let data = await sendSignedPost(params: params, sharedSecret: sharedSecret) else {
            return
        }

        if let err = try? JSONDecoder().decode(APIErrorResponse.self, from: data), let code = err.error {
            Logger.shared.warn("Last.fm", "NowPlaying error \(code): \(err.message ?? "Unknown")")
        } else {
            Logger.shared.info("Last.fm", "Now Playing: \(track.artist) — \(track.title)")
        }
    }

    private func submitScrobble(_ scrobble: PendingScrobble) async {
        let success = await postScrobble(scrobble)
        if success {
            sessionScrobbleCount += 1
            lastScrobbledTrackTitle = scrobble.track
            Logger.shared.success("Last.fm", "Scrobbled: \(scrobble.artist) — \(scrobble.track)")
            await flushPendingQueue()
        } else {
            if pendingQueue.count >= maxQueueSize {
                pendingQueue.removeFirst()
            }
            pendingQueue.append(scrobble)
            pendingQueueCount = pendingQueue.count
            Logger.shared.warn("Last.fm", "Queued offline scrobble (\(pendingQueue.count) pending): \(scrobble.track)")
        }
    }

    private func flushPendingQueue() async {
        guard !pendingQueue.isEmpty else { return }
        var remaining: [PendingScrobble] = []
        for item in pendingQueue {
            if await postScrobble(item) {
                sessionScrobbleCount += 1
                lastScrobbledTrackTitle = item.track
            } else {
                remaining.append(item)
            }
        }
        pendingQueue = remaining
        pendingQueueCount = remaining.count
    }

    private func postScrobble(_ scrobble: PendingScrobble) async -> Bool {
        var params: [String: String] = [
            "method": "track.scrobble",
            "api_key": apiKey,
            "sk": sessionKey,
            "artist": scrobble.artist,
            "track": scrobble.track,
            "timestamp": String(scrobble.startedAt)
        ]
        if !scrobble.album.isEmpty {
            params["album"] = scrobble.album
        }
        if scrobble.duration > 0 {
            params["duration"] = String(scrobble.duration)
        }

        guard let data = await sendSignedPost(params: params, sharedSecret: sharedSecret) else {
            return false
        }

        if let err = try? JSONDecoder().decode(APIErrorResponse.self, from: data), let code = err.error {
            Logger.shared.warn("Last.fm", "Scrobble error \(code): \(err.message ?? "Unknown")")
            return false
        }
        return true
    }

    private func sendSignedPost(params: [String: String], sharedSecret: String) async -> Data? {
        var signed = params
        signed["api_sig"] = Self.generateSignature(params: params, secret: sharedSecret)
        signed["format"] = "json"

        var bodyComponents = URLComponents()
        bodyComponents.queryItems = signed
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }

        guard let encodedBody = bodyComponents.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
            .data(using: .utf8) else {
            return nil
        }

        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("iPresence-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = encodedBody

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode >= 500 {
                Logger.shared.warn("Last.fm", "Server error HTTP \(http.statusCode)")
                return nil
            }
            return data
        } catch {
            lastError = error.localizedDescription
            Logger.shared.warn("Last.fm", "Network error: \(error.localizedDescription)")
            return nil
        }
    }

    private static func generateSignature(params: [String: String], secret: String) -> String {
        let base = params
            .filter { $0.key != "format" && $0.key != "callback" }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)\($0.value)" }
            .joined() + secret

        let digest = Insecure.MD5.hash(data: Data(base.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
