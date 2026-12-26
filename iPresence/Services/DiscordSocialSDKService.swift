import AuthenticationServices
import CryptoKit
import Foundation
import Combine
import UIKit

/// Official, ToS-compliant Discord Rich Presence via the Discord Social SDK (1.11.25943)
/// + OAuth2 PKCE. Uses zero personal user tokens.
///
/// The single iPresence Discord Application ID is built into the app so anyone installing
/// the IPA only needs to tap "Sign In with Discord".
@MainActor
final class DiscordSocialSDKService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    /// Built-in Discord Application ID for iPresence.
    static let applicationID = "1585868876691013654"
    private static let applicationIDValue: UInt64 = 1585868876691013654
    private static let redirectURI = "discord-\(applicationID)://authorize/callback"
    private static let callbackScheme = "discord-\(applicationID)"

    @Published private(set) var isAuthenticated = false
    @Published private(set) var isAuthenticating = false
    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isReady = false
    @Published private(set) var connectedUsername: String?
    @Published private(set) var connectedDisplayName: String?
    @Published private(set) var statusLabel: String = "Disconnected"
    @Published private(set) var lastError: String?

    var hasSavedSession: Bool {
        !(KeychainHelper.loadString(account: KeychainHelper.discordOAuthAccessTokenAccount) ?? "").isEmpty
    }

    var onReady: (() -> Void)?

    private var accessToken: String = ""
    private var refreshToken: String = ""
    private var authSession: ASWebAuthenticationSession?
    private var callbackTimer: Timer?
    private var lastObservedStatus: Int32 = -1

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Int?
        let token_type: String?
    }

    private struct OAuthMeResponse: Decodable {
        struct User: Decodable {
            let username: String
            let global_name: String?
        }
        let user: User?
    }

    override init() {
        super.init()
        accessToken = KeychainHelper.loadString(account: KeychainHelper.discordOAuthAccessTokenAccount) ?? ""
        refreshToken = KeychainHelper.loadString(account: KeychainHelper.discordOAuthRefreshTokenAccount) ?? ""
        isAuthenticated = !accessToken.isEmpty
        if isAuthenticated {
            statusLabel = "Ready to Connect"
        }
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
            return window ?? ASPresentationAnchor()
        }
    }

    // MARK: - OAuth2 PKCE Sign-In

    func signIn() async -> Bool {
        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        let codeVerifier = Self.generateCodeVerifier()
        let codeChallenge = Self.codeChallenge(for: codeVerifier)
        let state = Self.generateState()

        var components = URLComponents(string: "https://discord.com/oauth2/authorize")
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: Self.applicationID),
            URLQueryItem(name: "scope", value: "openid sdk.social_layer_presence"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]

        guard let authURL = components?.url else {
            lastError = "Could not open Discord sign-in right now."
            return false
        }

        let callbackURL: URL? = await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: Self.callbackScheme
            ) { url, error in
                if let error {
                    let nsError = error as NSError
                    if nsError.code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        Task { @MainActor in
                            self.lastError = error.localizedDescription
                        }
                    }
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: url)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            if !session.start() {
                self.lastError = "Unable to open the Discord sign-in window."
                continuation.resume(returning: nil)
            }
        }
        self.authSession = nil

        guard let callbackURL,
              let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems else {
            return false
        }

        if let returnedState = queryItems.first(where: { $0.name == "state" })?.value,
           returnedState != state {
            lastError = "Sign-in check didn't match. Please try again."
            return false
        }

        if let errDesc = queryItems.first(where: { $0.name == "error_description" })?.value {
            lastError = errDesc
            return false
        }

        guard let code = queryItems.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            lastError = "Discord didn't finish signing in. Please try again."
            return false
        }

        let exchanged = await exchangeCodeForTokens(
            code: code,
            codeVerifier: codeVerifier
        )
        if exchanged {
            await fetchOAuthUserInfo()
            Logger.shared.success("Discord", "Signed in via official Discord OAuth2")
        }
        return exchanged
    }

    func signOut() {
        disconnect()
        ipr_discord_shutdown()
        KeychainHelper.deleteString(account: KeychainHelper.discordOAuthAccessTokenAccount)
        KeychainHelper.deleteString(account: KeychainHelper.discordOAuthRefreshTokenAccount)
        accessToken = ""
        refreshToken = ""
        isAuthenticated = false
        connectedUsername = nil
        connectedDisplayName = nil
        lastError = nil
        statusLabel = "Disconnected"
        Logger.shared.info("Discord", "Signed out of Discord")
    }

    // MARK: - Rich Presence Lifecycle

    func connect() {
        guard isAuthenticated, !accessToken.isEmpty else {
            lastError = "Sign in with Discord first to share your music."
            statusLabel = "Not signed in"
            return
        }

        lastError = nil
        statusLabel = "Connecting…"
        isConnected = true
        isConnecting = true
        isReady = false
        lastObservedStatus = -1

        accessToken.withCString { tokenPtr in
            ipr_discord_init(Self.applicationIDValue, tokenPtr)
        }
        ipr_discord_connect()
        startCallbackPump()
        Logger.shared.info("Discord", "Connecting to Discord…")
    }

    func disconnect() {
        stopCallbackPump()
        ipr_discord_disconnect()
        isConnected = false
        isConnecting = false
        isReady = false
        lastObservedStatus = -1
        statusLabel = isAuthenticated ? "Ready to Connect" : "Disconnected"
    }

    func updatePresence(
        track: TrackInfo?,
        artworkURL: URL?,
        presenceName: String,
        stateLine: String,
        showTimestamps: Bool,
        clearWhenPaused: Bool
    ) {
        guard isConnected, isReady else { return }

        guard let track, (track.status == .playing || !clearWhenPaused) else {
            ipr_discord_clear_presence()
            Logger.shared.info("Discord", "Cleared Listening status")
            return
        }

        let timestamps = showTimestamps ? track.discordTimestamps : nil
        let startMs = timestamps.map { UInt64(max(0, $0.start)) } ?? 0
        let endMs = timestamps.map { UInt64(max(0, $0.end)) } ?? 0
        let imageURLString = artworkURL?.absoluteString ?? ""
        let largeText = track.album.isEmpty ? track.title : track.album

        presenceName.withCString { namePtr in
            track.title.withCString { titlePtr in
                stateLine.withCString { statePtr in
                    imageURLString.withCString { imgPtr in
                        largeText.withCString { textPtr in
                            ipr_discord_update_presence(
                                namePtr,
                                titlePtr,
                                statePtr,
                                imgPtr,
                                textPtr,
                                startMs,
                                endMs
                            )
                        }
                    }
                }
            }
        }
        Logger.shared.info("Discord", "Updated: \(track.title) — \(stateLine)")
    }

    func refreshUserInfoIfNeeded() {
        guard isAuthenticated, connectedUsername == nil else { return }
        Task { [weak self] in
            await self?.fetchOAuthUserInfo()
        }
    }

    // MARK: - Callback Pump & Status Sync

    private func startCallbackPump() {
        stopCallbackPump()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pumpCallbacks()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        callbackTimer = timer
    }

    private func stopCallbackPump() {
        callbackTimer?.invalidate()
        callbackTimer = nil
    }

    private func pumpCallbacks() {
        ipr_discord_run_callbacks()
        let rawStatus = ipr_discord_get_status()
        guard rawStatus != lastObservedStatus else { return }
        lastObservedStatus = rawStatus

        switch rawStatus {
        case 0: // Disconnected
            isReady = false
            isConnecting = false
            statusLabel = "Disconnected"
        case 1: // Connecting
            isReady = false
            isConnecting = true
            statusLabel = "Connecting…"
        case 2: // Connected
            isReady = false
            isConnecting = true
            statusLabel = "Connected…"
        case 3: // Ready
            let becameReady = !isReady
            isReady = true
            isConnecting = false
            isConnected = true
            lastError = nil
            statusLabel = "Connected"
            Logger.shared.success("Discord", "Connected and ready!")
            if becameReady {
                onReady?()
            }
        case 4: // Reconnecting
            isReady = false
            isConnecting = true
            statusLabel = "Reconnecting…"
        case 5: // Disconnecting
            isReady = false
            isConnecting = false
            statusLabel = "Disconnecting…"
        default:
            break
        }
    }

    // MARK: - Token Exchange & Profile Lookup

    private func exchangeCodeForTokens(
        code: String,
        codeVerifier: String
    ) async -> Bool {
        guard let url = URL(string: "https://discord.com/api/oauth2/token") else { return false }

        var bodyComponents = URLComponents()
        bodyComponents.queryItems = [
            URLQueryItem(name: "client_id", value: Self.applicationID),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_verifier", value: codeVerifier)
        ]

        guard let encodedBody = bodyComponents.percentEncodedQuery?.data(using: .utf8) else {
            return false
        }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = encodedBody

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            guard (200...299).contains(http.statusCode) else {
                let raw = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                lastError = "Couldn't complete Discord sign-in (\(http.statusCode))."
                Logger.shared.error("Discord", "Token exchange failed (\(http.statusCode)): \(raw)")
                return false
            }

            let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
            accessToken = decoded.access_token
            KeychainHelper.saveString(decoded.access_token, account: KeychainHelper.discordOAuthAccessTokenAccount)
            if let refresh = decoded.refresh_token, !refresh.isEmpty {
                refreshToken = refresh
                KeychainHelper.saveString(refresh, account: KeychainHelper.discordOAuthRefreshTokenAccount)
            }
            isAuthenticated = true
            statusLabel = "Ready to Connect"
            return true
        } catch {
            lastError = "Sign-in error: \(error.localizedDescription)"
            Logger.shared.error("Discord", "Token exchange error: \(error.localizedDescription)")
            return false
        }
    }

    private func fetchOAuthUserInfo() async {
        guard !accessToken.isEmpty,
              let url = URL(string: "https://discord.com/api/v10/oauth2/@me") else { return }

        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return }
            let decoded = try JSONDecoder().decode(OAuthMeResponse.self, from: data)
            connectedUsername = decoded.user?.username
            connectedDisplayName = decoded.user?.global_name ?? decoded.user?.username
        } catch {
            // Non-fatal metadata lookup.
        }
    }

    // MARK: - PKCE Helpers

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func generateState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}