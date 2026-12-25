<p align="center">
  <img src="Gemini_Generated_Image.jpeg" alt="iPresence logo" width="220">
</p>

<h1 align="center">iPresence — Apple Music Rich Presence for Discord (iOS 18+)</h1>

<p align="center">
  <img src="low_res_New_Apple_Music_Default_M2irDkQJzK-6cb35487ae.png" alt="Apple Music" height="22" align="absmiddle">
  &rarr;
  <img src="discord-logo-discord-icon-transparent-free-png.webp" alt="Discord" height="22" align="absmiddle">
  Rich Presence (RPC) client for iOS.
</p>

A lightweight, native **iOS 18 SwiftUI** app that displays your currently playing **Apple Music** track as a **Listening** Rich Presence status on Discord — with **no paid Apple Developer account or paid provisioning profiles required**.

> ### 📝 Note for @civilbreak
> We're using this logo for now, but **we'll change it later**. This is a placeholder — please don't treat it as final artwork.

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
