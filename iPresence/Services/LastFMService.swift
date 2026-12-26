import CryptoKit
import Foundation
import Combine

enum ScrobbleEndpoint: String, CaseIterable, Identifiable, Sendable {
    case lastFM = "Last.fm"
    case libreFM = "Libre.fm (Free)"

    var id: String { rawValue }

    var apiURL: URL {
        switch self {
        case .lastFM: return URL(string: "https://ws.audioscrobbler.com/2.0/")!
        case .libreFM: return URL(string: "https://libre.fm/2.0/")!
        }
    }

    var webAuthBaseURL: String {
        switch self {
        case .lastFM: return "https://www.last.fm/api/auth/"
        case .libreFM: return "https://libre.fm/api/auth/"
        }
    }
}

struct PendingScrobble: Sendable, Codable {
    let artist: String
    let track: String
    let album: String
    let duration: Int
    let startedAt: Int
}

@MainActor
final class LastFMService: ObservableObject {
    @Published private(set) var isSignedIn = false
    @Published private(set) var username: String = ""
    @Published private(set) var isAuthenticating = false
    @Published private(set) var lastError: String?
    @Published private(set) var sessionScrobbleCount = 0
    @Published private(set) var pendingQueueCount = 0
    @Published private(set) var lastScrobbledTrackTitle: String?
    @Published private(set) var pendingWebAuthToken: String?
    @Published var activeEndpoint: ScrobbleEndpoint = .lastFM {
        didSet { UserDefaults.standard.set(activeEndpoint.rawValue, forKey: endpointDefaultsKey) }
    }

    private let queueDefaultsKey = "lastfm_pending_scrobbles_v1"
    private let endpointDefaultsKey = "lastfm_endpoint_v1"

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
    private let maxQueueSize = 100

    private struct SessionResponse: Decodable {
        struct Session: Decodable {
            let name: String
            let key: String
        }
        let session: Session?
        let error: Int?
        let message: String?
    }

    private struct TokenResponse: Decodable {
        let token: String?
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

        if let savedEndpoint = UserDefaults.standard.string(forKey: endpointDefaultsKey),
           let parsed = ScrobbleEndpoint(rawValue: savedEndpoint) {
            activeEndpoint = parsed
        }

        loadPendingQueue()
    }

    func restoreUsername(_ savedUsername: String) {
        if isSignedIn && !savedUsername.isEmpty {
            username = savedUsername
        }
    }

    // MARK: - Web Auth (Recommended — no password needed)

    func beginWebAuth(apiKey rawKey: String, sharedSecret rawSecret: String) async -> URL? {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !key.isEmpty, !secret.isEmpty else {
            lastError = "Enter your API Key and Shared Secret first."
            return nil
        }

        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        let params: [String: String] = [
            "method": "auth.getToken",
            "api_key": key
        ]

        guard let data = await sendSignedPost(params: params, sharedSecret: secret) else {
            return nil
        }

        do {
            let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
            guard let token = decoded.token, !token.isEmpty else {
                lastError = decoded.message ?? "Could not request auth token (code \(decoded.error ?? -1))."
                Logger.shared.error("Last.fm", lastError ?? "auth.getToken failed")
                return nil
            }

            KeychainHelper.saveString(key, account: KeychainHelper.lastFMAPIKeyAccount)
            KeychainHelper.saveString(secret, account: KeychainHelper.lastFMSecretAccount)
            apiKey = key
            sharedSecret = secret
            pendingWebAuthToken = token

            var components = URLComponents(string: activeEndpoint.webAuthBaseURL)
            components?.queryItems = [
                URLQueryItem(name: "api_key", value: key),
                URLQueryItem(name: "token", value: token)
            ]
            Logger.shared.info("Last.fm", "Opened browser authorization for \(activeEndpoint.rawValue)")
            return components?.url
        } catch {
            lastError = "Unexpected response from \(activeEndpoint.rawValue)."
            Logger.shared.error("Last.fm", "auth.getToken decode failed: \(error.localizedDescription)")
            return nil
        }
    }

    func completeWebAuth() async -> Bool {
        guard let token = pendingWebAuthToken, !token.isEmpty,
              !apiKey.isEmpty, !sharedSecret.isEmpty else {
            lastError = "Start browser authorization first."
            return false
        }

        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        let params: [String: String] = [
            "method": "auth.getSession",
            "api_key": apiKey,
            "token": token
        ]

        guard let data = await sendSignedPost(params: params, sharedSecret: sharedSecret) else {
            return false
        }

        do {
            let decoded = try JSONDecoder().decode(SessionResponse.self, from: data)
            if let session = decoded.session {
                KeychainHelper.saveString(session.key, account: KeychainHelper.lastFMSessionKeyAccount)
                sessionKey = session.key
                username = session.name
                isSignedIn = true
                pendingWebAuthToken = nil
                lastError = nil
                Logger.shared.success("Last.fm", "Authorized via Web Auth as \(session.name)")
                return true
            } else {
                let message = decoded.message ?? "Please approve access in your browser first, then tap Complete."
                lastError = message
                Logger.shared.warn("Last.fm", message)
                return false
            }
        } catch {
            lastError = "Unexpected response from \(activeEndpoint.rawValue)."
            Logger.shared.error("Last.fm", "auth.getSession decode failed: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Legacy Mobile Session Sign-In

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
            let decoded = try JSONDecoder().decode(SessionResponse.self, from: data)
            if let session = decoded.session {
                KeychainHelper.saveString(key, account: KeychainHelper.lastFMAPIKeyAccount)
                KeychainHelper.saveString(secret, account: KeychainHelper.lastFMSecretAccount)
                KeychainHelper.saveString(session.key, account: KeychainHelper.lastFMSessionKeyAccount)

                apiKey = key
                sharedSecret = secret
                sessionKey = session.key
                username = session.name
                isSignedIn = true
                pendingWebAuthToken = nil
                lastError = nil

                Logger.shared.success("Last.fm", "Signed in as \(session.name)")
                return true
            } else {
                let message = decoded.message ?? "Authentication failed (code \(decoded.error ?? -1))."
                lastError = message
                Logger.shared.error("Last.fm", message)
                return false
            }
        } catch {
            lastError = "Unexpected response from \(activeEndpoint.rawValue)."
            Logger.shared.error("Last.fm", "Decode failed: \(error.localizedDescription)")
            return false
        }
    }

    func signOut() {
        KeychainHelper.deleteString(account: KeychainHelper.lastFMSessionKeyAccount)
        sessionKey = ""
        username = ""
        isSignedIn = false
        pendingWebAuthToken = nil
        lastError = nil
        resetActiveTrack()
        pendingQueue.removeAll()
        savePendingQueue()
        Logger.shared.info("Last.fm", "Signed out")
    }

    // MARK: - Playback Tracking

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

        if track.status == .playing && !didSendNowPlayingForCurrent && !track.artist.isEmpty && !track.title.isEmpty {
            didSendNowPlayingForCurrent = true
            Task { [weak self] in
                await self?.sendNowPlaying(for: track)
            }
        }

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

    // MARK: - Queue Persistence

    private func loadPendingQueue() {
        guard let data = UserDefaults.standard.data(forKey: queueDefaultsKey),
              let decoded = try? JSONDecoder().decode([PendingScrobble].self, from: data) else {
            pendingQueue = []
            pendingQueueCount = 0;
            return
        }
        pendingQueue = decoded
        pendingQueueCount = decoded.count
    }

    private func savePendingQueue() {
        pendingQueueCount = pendingQueue.count
        if pendingQueue.isEmpty {
            UserDefaults.standard.removeObject(forKey: queueDefaultsKey)
        } else if let encoded = try? JSONEncoder().encode(pendingQueue) {
            UserDefaults.standard.set(encoded, forKey: queueDefaultsKey)
        }
    }

    // MARK: - API Calls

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
            Logger.shared.success("Last.fm", "Scrobbled (\(activeEndpoint.rawValue)): \(scrobble.artist) — \(scrobble.track)")
            await flushPendingQueue()
        } else {
            if pendingQueue.count >= maxQueueSize {
                pendingQueue.removeFirst()
            }
            pendingQueue.append(scrobble)
            savePendingQueue()
            Logger.shared.warn("Last.fm", "Queued offline scrobble (\(pendingQueue.count) pending): \(scrobble.track)")
        }
    }

    func flushPendingQueue() async {
        guard !pendingQueue.isEmpty, isSignedIn else { return }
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
        savePendingQueue()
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

        var request = URLRequest(url: activeEndpoint.apiURL, timeoutInterval: 10)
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
