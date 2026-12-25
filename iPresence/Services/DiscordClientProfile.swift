import Foundation

/// Shared browser/client metadata so Discord Gateway WebSocket handshakes,
/// IDENTIFY payloads, and REST requests (`external-assets`) present a single
/// consistent client profile without bot-only fields like `intents`.
enum DiscordClientProfile {
    static let origin = "https://discord.com"
    static let referer = "https://discord.com/channels/@me"
    static let clientBuildNumber = 355624

    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.patchVersion > 0 {
            return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        }
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    static var userAgentOSVersion: String {
        osVersion.replacingOccurrences(of: ".", with: "_")
    }

    static var browserVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).0"
    }

    static var userAgent: String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS \(userAgentOSVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(browserVersion) Mobile/15E148 Safari/604.1"
    }

    static var systemLocale: String {
        Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
    }

    static var properties: [String: Any] {
        [
            "os": "iOS",
            "browser": "Safari",
            "device": "iPhone",
            "system_locale": systemLocale,
            "browser_user_agent": userAgent,
            "browser_version": browserVersion,
            "os_version": osVersion,
            "referrer": "",
            "referring_domain": "",
            "referrer_current": "",
            "referring_domain_current": "",
            "release_channel": "stable",
            "client_build_number": clientBuildNumber,
            "client_event_source": NSNull()
        ]
    }

    static var superPropertiesBase64: String? {
        guard let data = try? JSONSerialization.data(withJSONObject: properties) else {
            return nil
        }
        return data.base64EncodedString()
    }
}
