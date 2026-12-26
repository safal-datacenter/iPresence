<p align="center">
  <img src="assets/images/ipresence-logo.png" alt="iPresence logo" width="180">
</p>

<h1 align="center">iPresence</h1>

<p align="center">
  <img src="assets/images/apple-music-icon.png" alt="Apple Music" height="22" align="absmiddle">
  &nbsp;&rarr;&nbsp;
  <img src="assets/images/discord-icon.webp" alt="Discord" height="22" align="absmiddle">
  &nbsp;<strong>Native Apple Music Rich Presence for Discord on iPhone &amp; iPad</strong>
</p>

<p align="center">
  <a href="https://github.com/safal-datacenter/iPresence/releases">Releases</a> ·
  <a href="https://github.com/safal-datacenter/iPresence/issues">Report a Bug</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#features">Features</a> ·
  <a href="#contact">Contact</a>
</p>

---

**iPresence** is a lightweight, native SwiftUI app for **iOS 15+ and iPadOS 15+** that displays your currently playing Apple Music track as a live **Listening** Rich Presence status on Discord — using Discord's **official Social SDK** and OAuth2 sign-in.

No Discord token grabbing, no Developer Portal setup, and no creating your own Discord app. Just install the `.ipa`, tap **Sign In with Discord**, and start listening.

---

## Features

- **Official Discord Social SDK + OAuth2 Sign-In** — Uses Discord's official OAuth2 sign-in with a built-in Application ID. No self-bot tokens, no manual App ID entry, and no ToS-violating Gateway hacks.
- **Live Apple Music Tracking** — Detects track changes instantly via `MediaPlayer` (`MPMusicPlayerController.systemMusicPlayer`) with a lightweight fallback poll.
- **High-Resolution Album Artwork** — Automatically fetches crisp cover art via the iTunes Search API with caching and reliable fallback.
- **Animated Album Cover Art (In-App)** — Plays Apple Music motion covers as a smooth, muted looping preview inside iPresence (Discord itself displays the static high-res cover).
- **Universal iPhone & iPad Support** — Works on **iOS 15.0+** and **iPadOS 15.0+**, including landscape orientations and iPad Split View multitasking.
- **Background Keep-Alive** — Uses a silent, zero-volume `AVAudioEngine` loop (`.mixWithOthers`) so your Discord status keeps updating while your screen is locked without interrupting playback.
- **Auto-Connect & Playback Reminders** — Connects automatically when opened, and optionally sends a gentle notification reminder if Apple Music is playing while iPresence isn't connected yet.
- **Centralized Scrobbling** — Built-in **ListenBrainz** (100% free) and **Libre.fm / Last.fm** support in one clean Settings section with live session counters and offline queuing.
- **Customizable Presence Format** — Choose your header name style, subtitle format, progress bar timestamps, album art toggles, and pause behavior.
- **Private & Secure** — OAuth2 sessions and scrobbling credentials are stored strictly in your device's encrypted **iOS Keychain**. Nothing is sent to third-party servers.
- **In-App Logs & Device Info** — Live Discord-style preview card, filterable **Logs** tab for troubleshooting, and real device/OS info in Settings.

> **Note about Discord's controller icon:** Discord automatically displays an *Embedded (Console or Game)* icon next to apps using the official Social SDK. iPresence already broadcasts your track using the **Listening** activity type, and Discord does not allow third-party apps to replace that icon with Spotify's exclusive integration icon.

---

## Requirements

- **iPhone or iPad** running **iOS 15.0 / iPadOS 15.0** or later
- **Apple Music** app
- A **Discord** account
- A sideloading tool to install the `.ipa` (see below)

---

## Installation

### Option 1: Install the `.ipa` (Recommended)

1. Download the latest `iPresence.ipa` from the [**Releases**](https://github.com/safal-datacenter/iPresence/releases) page.
2. Sideload the `.ipa` onto your iPhone or iPad using one of the tools below:
   - [**SideStore**](https://sidestore.io/) (on-device refreshing, no PC needed after initial setup)
   - [**AltStore**](https://altstore.io/) (free, refreshes over Wi-Fi with AltServer)
   - [**Sideloadly**](https://sideloadly.io/) (Windows & macOS)
   - [**LiveContainer**](https://github.com/LiveContainer/LiveContainer) / **TrollStore** (if supported on your device)
3. Open **iPresence** and allow **Media Library** access when prompted.
4. Tap **Sign In with Discord** and approve the official OAuth2 prompt.
5. Play any song in **Apple Music** — your Discord status will update automatically.

> **Tip:** Open the in-app **Setup Guide & Tips** sheet for optional mini-guides on **Shortcuts automation** (auto-opening iPresence when Apple Music starts), reminder notifications, background keep-alive, animated cover art, and scrobbling.

### Option 2: Build from Source (Xcode)

1. Clone this repository and checkout the `redesign-by-n0tishaan` branch:
   ```bash
   git clone -b redesign-by-n0tishaan https://github.com/safal-datacenter/iPresence.git
   ```
2. Open `iPresence.xcodeproj` in **Xcode**.
3. Select your Signing Team under **Signing & Capabilities** (and update the Bundle Identifier if needed).
4. Connect your iPhone/iPad and click **Run**.

*(The Discord Social SDK framework is embedded under `Frameworks/discord_partner_sdk.xcframework`.)*

---

## Scrobbling (Optional)

All scrobbling options live under **Settings → Scrobbling**:

- [**ListenBrainz**](https://listenbrainz.org/settings/) *(Recommended, Free)* — Paste your User Token from Settings. Open-source and completely free; can also import your Last.fm history automatically.
- [**Libre.fm**](https://libre.fm/) *(Free)* — Always free alternative using the Audioscrobbler protocol.
- [**Last.fm**](https://www.last.fm/) — Free accounts can scrobble using an existing Last.fm API key (created before Dec 1, 2026) via Web Auth.

---

## Project Assets

- `assets/images/ipresence-logo.png` — Official iPresence logo used in documentation
- `assets/images/apple-music-icon.png` — Apple Music icon
- `assets/images/discord-icon.webp` — Discord icon
- `iPresence/Assets.xcassets/AppIcon.appiconset/AppIcon.png` — Xcode app icon (unchanged)

---

## Relevant Links

- [iPresence Repository](https://github.com/safal-datacenter/iPresence)
- [Releases & Downloads](https://github.com/safal-datacenter/iPresence/releases)
- [Issues & Feature Requests](https://github.com/safal-datacenter/iPresence/issues)
- [Discord Social SDK Docs](https://discord.com/developers/docs/discord-social-sdk/overview)
- [SideStore](https://sidestore.io/) · [AltStore](https://altstore.io/) · [Sideloadly](https://sideloadly.io/)
- [ListenBrainz](https://listenbrainz.org/) · [Libre.fm](https://libre.fm/) · [Last.fm](https://www.last.fm/)

---

## Contact

Have a question, bug report, or feedback? Reach out on Discord or open an issue on GitHub:

- **n0tishaan** — `@naashiishaan`
- **CivilBreak63501** — `@civilbreak63501`