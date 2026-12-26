import Foundation
import Observation

enum DiscordConnectionMode: String, CaseIterable, Identifiable {
    case webhook = "webhook"
    case gateway = "gateway"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .webhook: return "Official Webhook (ToS-Safe)"
        case .gateway: return "Gateway Presence (Token)"
        }
    }

    var shortLabel: String {
        switch self {
        case .webhook: return "Webhook"
        case .gateway: return "Gateway"
        }
    }
}

enum PresenceNameStyle: String, CaseIterable, Identifiable {
    case appleMusic = "Apple Music"
    case trackTitle = "Track Title"
    case artistName = "Artist Name"
    case custom = "Custom"

    var id: String { rawValue }
}

enum StateFormatStyle: String, CaseIterable, Identifiable {
    case artistAndAlbum = "Artist — Album"
    case artistOnly = "Artist Only"
    case albumOnly = "Album Only"

    var id: String { rawValue }
}

enum DiscordUserStatus: String, CaseIterable, Identifiable {
    case online = "online"
    case idle = "idle"
    case dnd = "dnd"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .online: return "Online"
        case .idle: return "Idle"
        case .dnd: return "Do Not Disturb"
        }
    }
}

@Observable
@MainActor
final class AppSettings {
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let discordConnectionMode = "discordConnectionMode"
        static let applicationID = "applicationID"
        static let presenceNameStyle = "presenceNameStyle"
        static let customPresenceName = "customPresenceName"
        static let stateFormatStyle = "stateFormatStyle"
        static let clearWhenPaused = "clearWhenPaused"
        static let showAlbumArtwork = "showAlbumArtwork"
        static let keepAliveEnabled = "keepAliveEnabled"
        static let keepMobileNotifications = "keepMobileNotifications"
        static let autoConnect = "autoConnect"
        static let showTimestamps = "showTimestamps"
        static let discordStatus = "discordStatus"
        static let defaultLargeImageKey = "defaultLargeImageKey"
        static let hasSeenSetupGuide = "hasSeenSetupGuide"
        static let lastFMEnabled = "lastFMEnabled"
        static let lastFMUsername = "lastFMUsername"
        static let listenBrainzEnabled = "listenBrainzEnabled"
    }

    /// Choose between official Channel Webhook embeds (100% ToS-compliant, zero user token)
    /// or direct Discord Gateway Rich Presence (personal user token).
    var discordConnectionMode: DiscordConnectionMode {
        didSet { defaults.set(discordConnectionMode.rawValue, forKey: Keys.discordConnectionMode) }
    }

    /// Optional Discord Application ID (used for external album artwork proxy + Listening RPC).
    /// Leave blank to use the built-in default activity format without external artwork upload.
    var applicationID: String {
        didSet { defaults.set(applicationID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.applicationID) }
    }

    var presenceNameStyle: PresenceNameStyle {
        didSet { defaults.set(presenceNameStyle.rawValue, forKey: Keys.presenceNameStyle) }
    }

    var customPresenceName: String {
        didSet { defaults.set(customPresenceName, forKey: Keys.customPresenceName) }
    }

    var stateFormatStyle: StateFormatStyle {
        didSet { defaults.set(stateFormatStyle.rawValue, forKey: Keys.stateFormatStyle) }
    }

    var clearWhenPaused: Bool {
        didSet { defaults.set(clearWhenPaused, forKey: Keys.clearWhenPaused) }
    }

    var showAlbumArtwork: Bool {
        didSet { defaults.set(showAlbumArtwork, forKey: Keys.showAlbumArtwork) }
    }

    var keepAliveEnabled: Bool {
        didSet { defaults.set(keepAliveEnabled, forKey: Keys.keepAliveEnabled) }
    }

    /// Sends `afk: true` on Discord Gateway presence updates so Discord does not
    /// suppress mobile push notifications while iPresence is connected.
    var keepMobileNotifications: Bool {
        didSet { defaults.set(keepMobileNotifications, forKey: Keys.keepMobileNotifications) }
    }

    var autoConnect: Bool {
        didSet { defaults.set(autoConnect, forKey: Keys.autoConnect) }
    }

    var showTimestamps: Bool {
        didSet { defaults.set(showTimestamps, forKey: Keys.showTimestamps) }
    }

    var discordStatus: DiscordUserStatus {
        didSet { defaults.set(discordStatus.rawValue, forKey: Keys.discordStatus) }
    }

    var defaultLargeImageKey: String {
        didSet { defaults.set(defaultLargeImageKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.defaultLargeImageKey) }
    }

    var hasSeenSetupGuide: Bool {
        didSet { defaults.set(hasSeenSetupGuide, forKey: Keys.hasSeenSetupGuide) }
    }

    var lastFMEnabled: Bool {
        didSet { defaults.set(lastFMEnabled, forKey: Keys.lastFMEnabled) }
    }

    var lastFMUsername: String {
        didSet { defaults.set(lastFMUsername.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.lastFMUsername) }
    }

    var listenBrainzEnabled: Bool {
        didSet { defaults.set(listenBrainzEnabled, forKey: Keys.listenBrainzEnabled) }
    }

    init() {
        self.discordConnectionMode = DiscordConnectionMode(rawValue: defaults.string(forKey: Keys.discordConnectionMode) ?? "") ?? .gateway
        self.applicationID = defaults.string(forKey: Keys.applicationID) ?? ""
        self.presenceNameStyle = PresenceNameStyle(rawValue: defaults.string(forKey: Keys.presenceNameStyle) ?? "") ?? .appleMusic
        self.customPresenceName = defaults.string(forKey: Keys.customPresenceName) ?? "Apple Music"
        self.stateFormatStyle = StateFormatStyle(rawValue: defaults.string(forKey: Keys.stateFormatStyle) ?? "") ?? .artistAndAlbum
        self.clearWhenPaused = defaults.object(forKey: Keys.clearWhenPaused) as? Bool ?? true
        self.showAlbumArtwork = defaults.object(forKey: Keys.showAlbumArtwork) as? Bool ?? true
        self.keepAliveEnabled = defaults.object(forKey: Keys.keepAliveEnabled) as? Bool ?? true
        self.keepMobileNotifications = defaults.object(forKey: Keys.keepMobileNotifications) as? Bool ?? true
        self.autoConnect = defaults.object(forKey: Keys.autoConnect) as? Bool ?? false
        self.showTimestamps = defaults.object(forKey: Keys.showTimestamps) as? Bool ?? true
        self.discordStatus = DiscordUserStatus(rawValue: defaults.string(forKey: Keys.discordStatus) ?? "") ?? .online
        self.defaultLargeImageKey = defaults.string(forKey: Keys.defaultLargeImageKey) ?? ""
        self.hasSeenSetupGuide = defaults.bool(forKey: Keys.hasSeenSetupGuide)
        self.lastFMEnabled = defaults.object(forKey: Keys.lastFMEnabled) as? Bool ?? false
        self.lastFMUsername = defaults.string(forKey: Keys.lastFMUsername) ?? ""
        self.listenBrainzEnabled = defaults.object(forKey: Keys.listenBrainzEnabled) as? Bool ?? false
    }

    func resolvedPresenceName(for track: TrackInfo) -> String {
        switch presenceNameStyle {
        case .appleMusic:
            return "Apple Music"
        case .trackTitle:
            return track.title.isEmpty ? "Apple Music" : track.title
        case .artistName:
            return track.artist.isEmpty ? "Apple Music" : track.artist
        case .custom:
            let trimmed = customPresenceName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Apple Music" : trimmed
        }
    }

    func resolvedState(for track: TrackInfo) -> String {
        let artist = track.artist.isEmpty ? "Unknown Artist" : track.artist
        let album = track.album.isEmpty ? "" : track.album
        switch stateFormatStyle {
        case .artistAndAlbum:
            return album.isEmpty ? artist : "\(artist) — \(album)"
        case .artistOnly:
            return artist
        case .albumOnly:
            return album.isEmpty ? artist : album
        }
    }
}
