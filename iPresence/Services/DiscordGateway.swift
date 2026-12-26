import Foundation
import Observation

enum GatewayConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(username: String, displayName: String, avatarURL: URL?)
    case reconnecting(attempt: Int)
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var shortLabel: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .reconnecting(let attempt): return "Reconnecting (\(attempt))…"
        case .failed: return "Error"
        }
    }
}

struct DiscordPresencePayload: Sendable {
    let status: String
    let afk: Bool
    let applicationID: String?
    let name: String
    let details: String
    let state: String
    let largeImage: String?
    let largeText: String?
    let startTimestampMs: Int64?
    let endTimestampMs: Int64?
}

@Observable
@MainActor
final class DiscordGateway {
    private(set) var connectionState: GatewayConnectionState = .disconnected
    private(set) var lastPresenceSentAt: Date?

    var onReady: (() -> Void)?

    private let defaultGatewayURL = URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!
    private var session: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    private var token: String = ""
    private var defaultAFK = true
    private var defaultStatus = "online"
    private var shouldStayConnected = false
    private var sequenceNumber: Int?
    private var sessionID: String?
    private var resumeGatewayURL: URL?
    private var cachedUserProfile: (username: String, displayName: String, avatarURL: URL?)?
    private var awaitingHeartbeatAck = false
    private var reconnectAttempt = 0
    private var invalidSessionCount = 0
    private var heartbeatIntervalMs: Int = 41250

    func connect(token: String, status: String = "online", afk: Bool = true) {
        let trimmed = KeychainHelper.sanitizeToken(token)
        guard !trimmed.isEmpty else {
            connectionState = .failed("Add your Discord token in Settings first.")
            Logger.shared.error("Discord", "Cannot connect: token is empty")
            return
        }

        self.token = trimmed
        self.defaultStatus = status
        self.defaultAFK = afk
        shouldStayConnected = true
        reconnectAttempt = 0
        invalidSessionCount = 0
        resetResumeState()
        reconnectTask?.cancel()
        reconnectTask = nil

        openSocket(isReconnect: false)
    }

    func disconnect() {
        shouldStayConnected = false
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownSocket(sendClearPresence: true)
        resetResumeState()
        connectionState = .disconnected
        Logger.shared.info("Discord", "Disconnected from Discord Gateway")
    }

    func updatePresence(_ payload: DiscordPresencePayload?) {
        guard let task = webSocketTask, connectionState.isConnected else { return }

        let activities: [[String: Any]]
        if let payload {
            var activity: [String: Any] = [
                "name": payload.name,
                "type": 2, // 2 = Listening
                "details": payload.details,
                "state": payload.state
            ]

            if let appID = payload.applicationID?.trimmingCharacters(in: .whitespacesAndNewlines), !appID.isEmpty {
                activity["application_id"] = appID
            }

            if let start = payload.startTimestampMs, let end = payload.endTimestampMs {
                activity["timestamps"] = [
                    "start": start,
                    "end": end
                ]
            }

            var assets: [String: Any] = [:]
            if let largeImage = payload.largeImage, !largeImage.isEmpty {
                assets["large_image"] = largeImage
            }
            if let largeText = payload.largeText, !largeText.isEmpty {
                assets["large_text"] = largeText
            }
            if !assets.isEmpty {
                activity["assets"] = assets
            }

            activities = [activity]
        } else {
            activities = []
        }

        let afk = payload?.afk ?? defaultAFK
        let status = payload?.status ?? defaultStatus
        let since: Any = afk ? Int64(Date().timeIntervalSince1970 * 1000) : NSNull()

        let presenceObject: [String: Any] = [
            "op": 3,
            "d": [
                "since": since,
                "activities": activities,
                "status": status,
                "afk": afk
            ]
        ]

        sendJSON(presenceObject, on: task)
        lastPresenceSentAt = Date()

        if let payload {
            Logger.shared.success("RPC", "Updated: \(payload.details) — \(payload.state)")
        } else {
            Logger.shared.info("RPC", "Cleared active presence")
        }
    }

    // MARK: - Socket Lifecycle

    private func resetResumeState() {
        sessionID = nil
        resumeGatewayURL = nil
        sequenceNumber = nil
        cachedUserProfile = nil
    }

    private func canResume() -> Bool {
        guard let sessionID, !sessionID.isEmpty, sequenceNumber != nil else {
            return false
        }
        return true
    }

    private func openSocket(isReconnect: Bool) {
        tearDownSocket(sendClearPresence: false)

        if isReconnect {
            connectionState = .reconnecting(attempt: reconnectAttempt)
        } else {
            connectionState = .connecting
        }

        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        let session = URLSession(configuration: config)
        self.session = session

        let targetURL = (isReconnect && canResume()) ? (resumeGatewayURL ?? defaultGatewayURL) : defaultGatewayURL
        var request = URLRequest(url: targetURL)
        request.setValue(DiscordClientProfile.origin, forHTTPHeaderField: "Origin")
        request.setValue(DiscordClientProfile.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("\(DiscordClientProfile.systemLocale),en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let task = session.webSocketTask(with: request)
        // Discord's READY payload for user accounts routinely exceeds URLSessionWebSocketTask's 1 MB default.
        task.maximumMessageSize = 64 * 1024 * 1024
        self.webSocketTask = task
        task.resume()

        let mode = (isReconnect && canResume()) ? "resuming session" : "connecting"
        Logger.shared.info("Discord", isReconnect ? "Reconnecting (\(mode), attempt \(reconnectAttempt))…" : "Connecting to Discord Gateway v10…")

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(for: task)
        }
    }

    private func tearDownSocket(sendClearPresence: Bool) {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil

        if sendClearPresence, let task = webSocketTask, connectionState.isConnected {
            let clear: [String: Any] = [
                "op": 3,
                "d": [
                    "since": NSNull(),
                    "activities": [],
                    "status": "online",
                    "afk": false
                ]
            ]
            sendJSON(clear, on: task)
        }

        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        session?.invalidateAndCancel()
        session = nil
        awaitingHeartbeatAck = false
    }

    private func receiveLoop(for task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                let data: Data
                switch message {
                case .string(let text):
                    guard let encoded = text.data(using: .utf8) else { continue }
                    data = encoded
                case .data(let raw):
                    data = raw
                @unknown default:
                    continue
                }
                handleGatewayMessage(data, from: task)
            } catch {
                guard !Task.isCancelled else { return }
                let closeCode = task.closeCode
                handleDisconnect(closeCode: closeCode, error: error)
                return
            }
        }
    }

    private func handleGatewayMessage(_ data: Data, from task: URLSessionWebSocketTask) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let op = json["op"] as? Int else {
            return
        }

        if let s = json["s"] as? Int {
            sequenceNumber = s
        }

        switch op {
        case 10: // Hello
            if let d = json["d"] as? [String: Any],
               let interval = d["heartbeat_interval"] as? Int {
                heartbeatIntervalMs = max(5000, interval)
            }
            startHeartbeat(for: task)
            if canResume() {
                sendResume(on: task)
            } else {
                sendIdentify(on: task)
            }

        case 11: // Heartbeat ACK
            awaitingHeartbeatAck = false

        case 1: // Server requests immediate heartbeat
            sendHeartbeat(on: task)

        case 7: // Reconnect requested by Discord
            Logger.shared.warn("Discord", "Gateway requested reconnect (OP 7) — will attempt RESUME")
            scheduleReconnect(resetAttempt: false)

        case 9: // Invalid Session
            let resumable = (json["d"] as? Bool) ?? false
            invalidSessionCount += 1
            if !resumable {
                resetResumeState()
            }
            if invalidSessionCount >= 2 {
                shouldStayConnected = false
                tearDownSocket(sendClearPresence: false)
                connectionState = .failed("Discord rejected the session (OP 9). Wait a moment before retrying.")
                Logger.shared.error("Discord", "Repeated invalid session (OP 9); stopped auto-retry to protect your account")
            } else {
                Logger.shared.warn("Discord", "Invalid session (OP 9, resumable: \(resumable)); retrying after cooldown…")
                scheduleReconnect(resetAttempt: false, minimumDelay: resumable ? 2.0 : 5.0)
            }

        case 0: // Dispatch
            guard let eventName = json["t"] as? String else { return }
            if eventName == "READY", let d = json["d"] as? [String: Any] {
                handleReadyEvent(d)
            } else if eventName == "RESUMED" {
                handleResumedEvent()
            }

        default:
            break
        }
    }

    private func handleReadyEvent(_ data: [String: Any]) {
        reconnectAttempt = 0
        invalidSessionCount = 0

        if let sid = data["session_id"] as? String, !sid.isEmpty {
            sessionID = sid
        }

        if let rawResume = data["resume_gateway_url"] as? String,
           var components = URLComponents(string: rawResume) {
            components.queryItems = [
                URLQueryItem(name: "v", value: "10"),
                URLQueryItem(name: "encoding", value: "json")
            ]
            resumeGatewayURL = components.url
        }

        var username = "Discord User"
        var displayName = "Discord User"
        var avatarURL: URL?

        if let user = data["user"] as? [String: Any] {
            username = user["username"] as? String ?? username
            displayName = (user["global_name"] as? String)?.isEmpty == false
                ? (user["global_name"] as! String)
                : username

            if let id = user["id"] as? String,
               let avatarHash = user["avatar"] as? String,
               !avatarHash.isEmpty {
                avatarURL = URL(string: "https://cdn.discordapp.com/avatars/\(id)/\(avatarHash).png?size=128")
            }
        }

        cachedUserProfile = (username, displayName, avatarURL)
        connectionState = .connected(username: username, displayName: displayName, avatarURL: avatarURL)
        Logger.shared.success("Discord", "Connected as \(displayName) (@\(username))")
        onReady?()
    }

    private func handleResumedEvent() {
        reconnectAttempt = 0
        invalidSessionCount = 0
        if let profile = cachedUserProfile {
            connectionState = .connected(username: profile.username, displayName: profile.displayName, avatarURL: profile.avatarURL)
        } else {
            connectionState = .connected(username: "Discord User", displayName: "Discord User", avatarURL: nil)
        }
        Logger.shared.success("Discord", "Session resumed seamlessly (OP 6)")
        onReady?()
    }

    private func sendIdentify(on task: URLSessionWebSocketTask) {
        let identify: [String: Any] = [
            "op": 2,
            "d": [
                "token": token,
                "capabilities": 30717,
                "properties": DiscordClientProfile.properties,
                "presence": [
                    "status": defaultStatus,
                    "since": defaultAFK ? Int64(Date().timeIntervalSince1970 * 1000) : 0,
                    "activities": [] as [[String: Any]],
                    "afk": defaultAFK
                ],
                "compress": false,
                "client_state": [
                    "guild_versions": [:] as [String: Any]
                ]
            ]
        ]
        sendJSON(identify, on: task)
    }

    private func sendResume(on task: URLSessionWebSocketTask) {
        guard let sessionID, let sequenceNumber else {
            sendIdentify(on: task)
            return
        }
        let resume: [String: Any] = [
            "op": 6,
            "d": [
                "token": token,
                "session_id": sessionID,
                "seq": sequenceNumber
            ]
        ]
        sendJSON(resume, on: task)
        Logger.shared.info("Discord", "Sent RESUME (OP 6, seq \(sequenceNumber))")
    }

    private func startHeartbeat(for task: URLSessionWebSocketTask) {
        heartbeatTask?.cancel()
        let intervalMs = heartbeatIntervalMs

        heartbeatTask = Task { [weak self] in
            // Initial jitter per Discord Gateway docs
            let jitter = Double.random(in: 0.1...0.8)
            let initialDelayNs = UInt64(Double(intervalMs) * jitter * 1_000_000)
            try? await Task.sleep(nanoseconds: initialDelayNs)

            while !Task.isCancelled {
                guard let self else { return }
                if self.awaitingHeartbeatAck {
                    Logger.shared.warn("Discord", "Missed heartbeat ACK; reconnecting…")
                    self.scheduleReconnect(resetAttempt: false)
                    return
                }
                self.awaitingHeartbeatAck = true
                self.sendHeartbeat(on: task)

                try? await Task.sleep(nanoseconds: UInt64(intervalMs) * 1_000_000)
            }
        }
    }

    private func sendHeartbeat(on task: URLSessionWebSocketTask) {
        let payload: [String: Any] = [
            "op": 1,
            "d": sequenceNumber ?? NSNull()
        ]
        sendJSON(payload, on: task)
    }

    private func sendJSON(_ object: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { error in
            if let error {
                Task { @MainActor in
                    Logger.shared.warn("Discord", "Socket send error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func handleDisconnect(closeCode: URLSessionWebSocketTask.CloseCode, error: Error) {
        let rawCode = closeCode.rawValue
        if rawCode == 4004 {
            shouldStayConnected = false
            resetResumeState()
            tearDownSocket(sendClearPresence: false)
            connectionState = .failed("Authentication failed (4004). Check your Discord token in Settings.")
            Logger.shared.error("Discord", "Authentication failed (close code 4004)")
            return
        }

        if rawCode == 4010 || rawCode == 4011 || rawCode == 4012 || rawCode == 4013 || rawCode == 4014 {
            shouldStayConnected = false
            resetResumeState()
            tearDownSocket(sendClearPresence: false)
            connectionState = .failed("Gateway rejected connection (code \(rawCode)).")
            Logger.shared.error("Discord", "Gateway closed with non-retryable code \(rawCode)")
            return
        }

        if rawCode == 4007 || rawCode == 4009 {
            // Invalid seq or session timed out — clear resume state before reconnecting
            resetResumeState()
        }

        Logger.shared.warn("Discord", "Disconnected (code \(rawCode)): \(error.localizedDescription)")

        if shouldStayConnected {
            scheduleReconnect(resetAttempt: false)
        } else {
            connectionState = .disconnected
        }
    }

    private func scheduleReconnect(resetAttempt: Bool, minimumDelay: Double = 0) {
        guard shouldStayConnected else { return }
        reconnectTask?.cancel()

        if resetAttempt {
            reconnectAttempt = 1
        } else {
            reconnectAttempt += 1
        }

        let baseDelay = min(30.0, pow(2.0, Double(min(reconnectAttempt, 5))))
        let jitter = Double.random(in: 0.0...1.5)
        let delaySeconds = max(minimumDelay, baseDelay + jitter)
        connectionState = .reconnecting(attempt: reconnectAttempt)

        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.openSocket(isReconnect: true)
        }
    }
}
