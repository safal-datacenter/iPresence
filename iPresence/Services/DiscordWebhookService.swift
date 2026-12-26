import Foundation
import Observation

/// Official, ToS-compliant Discord connection using a Channel Webhook URL.
/// Posts a single "Now Playing" embed and edits it in place (`PATCH`) instead of spamming.
/// Requires no personal Discord user token.
@Observable
@MainActor
final class DiscordWebhookService {
    private(set) var isActive = false
    private(set) var lastStatus: String = "Idle"
    private(set) var lastError: String?
    private(set) var lastUpdatedAt: Date?

    private var webhookURL: String = ""
    private var activeMessageID: String?
    private var lastUpdateTask: Task<Void, Never>?
    private var rateLimitUntil: Date = .distantPast
    private let messageIDDefaultsKey = "discordWebhookMessageID"

    init() {
        webhookURL = KeychainHelper.loadString(account: KeychainHelper.discordWebhookURLAccount) ?? ""
        activeMessageID = UserDefaults.standard.string(forKey: messageIDDefaultsKey)
    }

    var hasSavedWebhook: Bool {
        Self.isValidWebhookURL(webhookURL)
    }

    static func isValidWebhookURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme == "https",
              let host = url.host?.lowercased(),
              (host == "discord.com" || host == "discordapp.com" || host == "ptb.discord.com" || host == "canary.discord.com") else {
            return false
        }
        let parts = url.pathComponents
        return parts.count >= 4 && parts[1] == "api" && parts[2] == "webhooks"
    }

    @discardableResult
    func saveWebhookURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            KeychainHelper.deleteString(account: KeychainHelper.discordWebhookURLAccount)
            webhookURL = ""
            clearStoredMessageID()
            lastError = nil
            Logger.shared.info("Webhook", "Discord webhook URL removed from Keychain")
            return true
        }

        guard Self.isValidWebhookURL(trimmed) else {
            lastError = "Enter a valid https://discord.com/api/webhooks/… URL."
            return false
        }

        if trimmed != webhookURL {
            clearStoredMessageID()
        }

        KeychainHelper.saveString(trimmed, account: KeychainHelper.discordWebhookURLAccount)
        webhookURL = trimmed
        lastError = nil
        Logger.shared.success("Webhook", "Discord webhook URL saved securely")
        return true
    }

    func start() {
        guard hasSavedWebhook else {
            lastError = "Add a valid Discord Webhook URL in Settings first."
            lastStatus = "Not configured"
            Logger.shared.error("Webhook", "Cannot start: webhook URL missing or invalid")
            return
        }
        isActive = true
        lastError = nil
        lastStatus = "Connected (Webhook)"
        Logger.shared.success("Webhook", "Official Discord Webhook mode active")
    }

    func stop(clearMessage: Bool = true) {
        lastUpdateTask?.cancel()
        lastUpdateTask = nil
        if clearMessage && isActive && hasSavedWebhook {
            Task { [weak self] in
                await self?.sendClearEmbed()
            }
        }
        isActive = false
        lastStatus = "Disconnected"
        Logger.shared.info("Webhook", "Stopped Discord Webhook updates")
    }

    func updatePresence(track: TrackInfo?, artworkURL: URL?, presenceName: String, stateLine: String, clearWhenPaused: Bool) {
        guard isActive, hasSavedWebhook else { return }
        lastUpdateTask?.cancel()
        lastUpdateTask = Task { [weak self] in
            guard let self else { return }
            if Date() < self.rateLimitUntil {
                let wait = self.rateLimitUntil.timeIntervalSinceNow
                if wait > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                }
            }
            guard !Task.isCancelled else { return }

            guard let track else {
                await self.sendClearEmbed()
                return
            }

            if track.status != .playing && clearWhenPaused {
                await self.sendClearEmbed()
                return
            }

            await self.upsertEmbed(track: track, artworkURL: artworkURL, presenceName: presenceName, stateLine: stateLine)
        }
    }

    func resetMessageThread() {
        clearStoredMessageID()
        Logger.shared.info("Webhook", "Will post a fresh Now Playing message on next update")
    }

    private func clearStoredMessageID() {
        activeMessageID = nil
        UserDefaults.standard.removeObject(forKey: messageIDDefaultsKey)
    }

    private func saveMessageID(_ id: String) {
        activeMessageID = id
        UserDefaults.standard.set(id, forKey: messageIDDefaultsKey)
    }

    private func sendClearEmbed() async {
        let payload: [String: Any] = [
            "username": "iPresence",
            "embeds": [
                [
                    "title": "Nothing Playing",
                    "description": "Apple Music is currently paused or stopped.",
                    "color": 0x5865F2,
                    "timestamp": ISO8601DateFormatter().string(from: Date())
                ]
            ]
        ]
        await sendOrEdit(payload: payload, summary: "Cleared Now Playing embed")
    }

    private func upsertEmbed(track: TrackInfo, artworkURL: URL?, presenceName: String, stateLine: String) async {
        let statusEmoji = track.status == .playing ? "▶️" : "⏸️"
        var embed: [String: Any] = [
            "title": track.title.isEmpty ? "Unknown Track" : track.title,
            "description": "\(statusEmoji) \(stateLine)",
            "color": track.status == .playing ? 0xFA243C : 0x747F8D,
            "author": ["name": "LISTENING TO \(presenceName.uppercased())"],
            "timestamp": ISO8601DateFormatter().string(from: Date())
        ]

        var fields: [[String: Any]] = []
        if !track.album.isEmpty {
            fields.append(["name": "Album", "value": track.album, "inline": true])
        }
        if track.duration > 0 {
            let progress = "\(TrackInfo.formattedTime(track.playbackTime)) / \(TrackInfo.formattedTime(track.duration))"
            fields.append(["name": "Progress", "value": progress, "inline": true])
        }
        if !fields.isEmpty {
            embed["fields"] = fields
        }

        if let artworkURL {
            embed["thumbnail"] = ["url": artworkURL.absoluteString]
        }

        embed["footer"] = ["text": "iPresence • Official Webhook"]

        let payload: [String: Any] = [
            "username": "iPresence",
            "embeds": [embed]
        ]

        await sendOrEdit(payload: payload, summary: "\(track.title) — \(stateLine)")
    }

    private func sendOrEdit(payload: [String: Any], summary: String) async {
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let baseURL = webhookURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        // Edit the existing message in place if we have one
        if let messageID = activeMessageID, !messageID.isEmpty,
           let editURL = URL(string: "\(baseURL)/messages/\(messageID)") {
            let result = await performRequest(url: editURL, method: "PATCH", body: body)
            if result == .success {
                lastUpdatedAt = Date()
                lastError = nil
                lastStatus = "Updated"
                Logger.shared.success("Webhook", "Edited: \(summary)")
                return
            }
            if result == .notFound {
                clearStoredMessageID()
            } else if result == .rateLimited {
                return
            } else {
                return
            }
        }

        // Otherwise post a new message with ?wait=true so Discord returns its message ID
        guard let postURL = URL(string: "\(baseURL)?wait=true") else { return }
        let result = await performRequest(url: postURL, method: "POST", body: body, captureMessageID: true)
        if result == .success {
            lastUpdatedAt = Date()
            lastError = nil
            lastStatus = "Updated"
            Logger.shared.success("Webhook", "Posted: \(summary)")
        }
    }

    private enum RequestResult {
        case success
        case notFound
        case rateLimited
        case failure
    }

    private struct MessageIDResponse: Decodable {
        let id: String
    }

    private struct RateLimitResponse: Decodable {
        let retry_after: Double?
    }

    private func performRequest(url: URL, method: String, body: Data, captureMessageID: Bool = false) async -> RequestResult {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("iPresence-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failure }

            if (200...299).contains(http.statusCode) {
                if captureMessageID, let decoded = try? JSONDecoder().decode(MessageIDResponse.self, from: data) {
                    saveMessageID(decoded.id)
                }
                return .success
            }

            if http.statusCode == 404 {
                return .notFound
            }

            if http.statusCode == 429 {
                let retryAfter = (try? JSONDecoder().decode(RateLimitResponse.self, from: data))?.retry_after ?? 2.0
                rateLimitUntil = Date().addingTimeInterval(max(1.0, retryAfter))
                lastError = "Rate limited by Discord (retry in \(Int(ceil(retryAfter)))s)"
                Logger.shared.warn("Webhook", "Rate limited (HTTP 429), retrying in \(String(format: "%.1f", retryAfter))s")
                return .rateLimited
            }

            lastError = "HTTP \(http.statusCode)"
            Logger.shared.warn("Webhook", "Discord webhook HTTP \(http.statusCode)")
            return .failure
        } catch {
            lastError = error.localizedDescription
            Logger.shared.warn("Webhook", "Network error: \(error.localizedDescription)")
            return .failure
        }
    }
}
