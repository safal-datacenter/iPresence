# iPresence — Apple Music Rich Presence for Discord (iOS 18+)

A lightweight, native **iOS 18 SwiftUI** app that displays your currently playing **Apple Music** track as a **Listening** Rich Presence status on Discord—with **no paid Apple Developer account or paid provisioning profiles required**.

## Features
- **Apple Music live tracking** via `MediaPlayer` (`MPMusicPlayerController.systemMusicPlayer`) with instant notifications and a lightweight fallback poll.
- **High-resolution album art** via the public iTunes Search API and Discord's `external-assets` endpoint (when an optional Application ID is provided).
- **Direct Discord Gateway v10 WebSocket** (`URLSessionWebSocketTask`) with jittered heartbeats, automatic reconnect backoff, live progress timestamps, and clean disconnect clearing.
- **Background keep-alive** using a silent, zero-volume `AVAudioEngine` loop with `.mixWithOthers` so your Discord status keeps updating after locking your iPhone without interrupting music.
- **Secure Keychain storage** — your Discord token is stored only in the encrypted iOS Keychain, never hardcoded or logged.
- **Zero paid entitlements** — `iPresence.entitlements` is completely empty (`<dict/>`), so it works with a free Apple ID, SideStore, AltStore, or Sideloadly.
- **Live Discord-style preview card**, customizable format settings, and a filterable **Logs** tab.

---

## Install Without a Paid Developer Account

### Option 1: Free Unsigned `.ipa` via GitHub Actions (No Mac Required)
1. Push this project folder to a GitHub repository.
2. Open the **Actions** tab and run **Build Unsigned IPA** (it also runs automatically on push to `main`/`master`).
3. Download the `iPresence-unsigned-ipa` artifact and unzip it to get `iPresence.ipa`.
4. Sideload `iPresence.ipa` onto your iOS 18 iPhone using **SideStore**, **AltStore**, or **Sideloadly** with your free Apple ID.

> Tip: SideStore can auto-refresh your free 7-day signature right from your iPhone over Wi-Fi.

### Option 2: Build Directly in Xcode (macOS + Free Apple ID)
1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you don't have it:
   ```bash
   brew install xcodegen
   ```
2. Generate the Xcode project:
   ```bash
   xcodegen generate
   ```
3. Open `iPresence.xcodeproj` in Xcode 16+.
4. Go to **Signing & Capabilities**, choose your **Personal Team** (free Apple ID), and change the **Bundle Identifier** to something unique (e.g. `com.yourname.ipresence`).
5. Plug in your iOS 18 iPhone, select it as the run destination, and press **Run**.
6. On your iPhone, go to **Settings → General → VPN & Device Management** and trust your developer profile.

---

## First-Time Setup in the App
1. Open **Settings** in iPresence and paste your Discord token (saved securely in the iOS Keychain).
2. *(Optional)* Create a free app at the [Discord Developer Portal](https://discord.com/developers/applications) and paste its **Application ID** in Settings to enable automatic album cover art via Discord's external-assets proxy.
3. On the **Presence** tab, tap **Allow Apple Music Access**.
4. Play a song in Apple Music and tap **Connect to Discord**.

---

## Notes
- **Discord Terms of Service:** Connecting to the Discord Gateway with a personal user token is against Discord's ToS. Use at your own discretion and never share your token.
- **What stays local:** No backend server is required—everything runs directly on your iPhone.
- **iOS 18 requirement:** Targets iOS 18.0+ (`arm64`) using SwiftUI and the `@Observable` macro.
