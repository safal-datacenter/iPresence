import AVFoundation
import MediaPlayer
import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject private var controller: RPCController
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var musicMonitor: MusicMonitor
    @EnvironmentObject private var socialSDK: DiscordSocialSDKService
    @EnvironmentObject private var keepAlive: KeepAliveService
    let onOpenSetup: () -> Void

    private var connectionColor: Color {
        if socialSDK.isReady {
            return .green
        }
        if socialSDK.isConnecting {
            return .orange
        }
        if socialSDK.lastError != nil {
            return .red
        }
        return .secondary
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {
                    statusHeaderCard

                    if musicMonitor.authorizationStatus != .authorized {
                        musicPermissionCard
                    }

                    discordPreviewCard

                    actionButtons

                    infoFooter
                }
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("iPresence")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        onOpenSetup()
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("Setup Guide")
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var statusHeaderCard: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(connectionColor)
                .frame(width: 12, height: 12)
                .overlay {
                    if socialSDK.isReady {
                        Circle()
                            .stroke(connectionColor.opacity(0.35), lineWidth: 5)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(socialSDK.statusLabel)
                    .font(.headline)

                if let error = socialSDK.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if socialSDK.isReady {
                    Text(socialSDK.connectedUsername.map { "Sharing as @\($0)" } ?? "Sharing your Apple Music live")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if socialSDK.isConnecting {
                    Text("Connecting to Discord…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if socialSDK.isAuthenticated {
                    Text(socialSDK.connectedUsername.map { "Signed in as @\($0)" } ?? "Signed in with Discord")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Sign in with Discord to get started")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text("ToS-Safe")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.15), in: Capsule())
                .foregroundStyle(.green)

            if keepAlive.isActive {
                Label("BG", systemImage: "moon.zzz.fill")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var musicPermissionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Apple Music Access Required", systemImage: "music.note.list")
                .font(.headline)
            Text("Allow Media & Apple Music access so iPresence can see the song title, artist, album, and progress.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                Task {
                    await musicMonitor.requestAuthorization()
                }
            } label: {
                Text("Allow Apple Music Access")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var discordPreviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("DISCORD PREVIEW")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let track = musicMonitor.currentTrack {
                    if settings.showAnimatedArtwork && track.animatedArtworkURL != nil {
                        Label("MOTION", systemImage: "sparkles")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(track.status.label.uppercased())
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            track.status == .playing ? Color.green.opacity(0.18) : Color.secondary.opacity(0.18),
                            in: Capsule()
                        )
                        .foregroundStyle(track.status == .playing ? .green : .secondary)
                }
            }

            if let track = musicMonitor.currentTrack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("LISTENING TO \(settings.resolvedPresenceName(for: track).uppercased())")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.75))

                    HStack(spacing: 14) {
                        artworkThumbnail(for: track)
                            .frame(width: 84, height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .lineLimit(2)

                            Text(settings.resolvedState(for: track))
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)

                            if !track.album.isEmpty && settings.stateFormatStyle == .artistOnly {
                                Text(track.album)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if settings.showTimestamps && track.duration > 0 {
                        progressBar(for: track)
                    }
                }
                .padding()
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.14, green: 0.15, blue: 0.21), Color(red: 0.10, green: 0.11, blue: 0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "music.note")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("Nothing Playing")
                        .font(.headline)
                    Text("Play a song in Apple Music to preview how it will look on Discord.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func artworkThumbnail(for track: TrackInfo) -> some View {
        ZStack {
            if let url = track.artworkURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    case .empty, .failure:
                        if let localImage = musicMonitor.localArtworkImage {
                            Image(uiImage: localImage)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            placeholderArtwork
                        }
                    @unknown default:
                        placeholderArtwork
                    }
                }
            } else if let localImage = musicMonitor.localArtworkImage {
                Image(uiImage: localImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholderArtwork
            }

            if settings.showAlbumArtwork,
               settings.showAnimatedArtwork,
               let motionURL = track.animatedArtworkURL {
                LoopingVideoView(url: motionURL, isPlaying: track.status == .playing)
                    .allowsHitTesting(false)
            }
        }
    }

    private var placeholderArtwork: some View {
        ZStack {
            Color.accentColor.opacity(0.25)
            Image(systemName: "music.quarternote.3")
                .font(.title2)
                .foregroundStyle(.white.opacity(0.85))
        }
    }

    private func progressBar(for track: TrackInfo) -> some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let elapsed: TimeInterval = {
                guard track.status == .playing else { return track.playbackTime }
                let delta = context.date.timeIntervalSince(track.capturedAt)
                return min(track.duration, max(0, track.playbackTime + delta))
            }()
            let ratio = track.duration > 0 ? min(1, max(0, elapsed / track.duration)) : 0

            VStack(spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.white.opacity(0.2))
                        Capsule()
                            .fill(.white)
                            .frame(width: geo.size.width * ratio)
                    }
                }
                .frame(height: 4)

                HStack {
                    Text(TrackInfo.formattedTime(elapsed))
                    Spacer()
                    Text(TrackInfo.formattedTime(track.duration))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                if !controller.hasRequiredCredentials {
                    Task {
                        let ok = await socialSDK.signIn()
                        if ok {
                            controller.connect()
                        }
                    }
                } else {
                    controller.toggleConnection()
                }
            } label: {
                HStack(spacing: 8) {
                    if socialSDK.isAuthenticating {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: primaryButtonIcon)
                    }
                    Text(primaryButtonTitle)
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.isConnected ? .red : .accentColor)
            .disabled(socialSDK.isAuthenticating)

            if socialSDK.isReady {
                Button {
                    musicMonitor.refreshNowPlaying(notify: false)
                    controller.pushCurrentPresence()
                } label: {
                    Label("Refresh Song", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var primaryButtonTitle: String {
        if socialSDK.isAuthenticating {
            return "Signing In…"
        }
        if controller.isConnected && !controller.isActivelyConnecting {
            return "Disconnect"
        }
        if controller.isActivelyConnecting {
            return "Cancel Connection"
        }
        if !controller.hasRequiredCredentials {
            return "Sign In with Discord"
        }
        return "Connect to Discord"
    }

    private var primaryButtonIcon: String {
        if controller.isConnected && !controller.isActivelyConnecting {
            return "stop.circle.fill"
        }
        if controller.isActivelyConnecting {
            return "xmark.circle.fill"
        }
        if !controller.hasRequiredCredentials {
            return "person.badge.key.fill"
        }
        return "bolt.fill"
    }

    private var infoFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.secondary)
            Text("Official Discord sign-in only — zero tokens, completely safe, stored privately on your device.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Looping Muted Motion Artwork View (iOS 15+)

private struct LoopingVideoView: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspectFill
        context.coordinator.configure(url: url, on: view.playerLayer, isPlaying: isPlaying)
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if context.coordinator.currentURL != url {
            context.coordinator.configure(url: url, on: uiView.playerLayer, isPlaying: isPlaying)
        } else if isPlaying {
            context.coordinator.player?.play()
        } else {
            context.coordinator.player?.pause()
        }
    }

    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class PlayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    final class Coordinator {
        var currentURL: URL?
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?

        func configure(url: URL, on layer: AVPlayerLayer, isPlaying: Bool) {
            teardown()
            currentURL = url

            let item = AVPlayerItem(url: url)
            let queuePlayer = AVQueuePlayer(playerItem: item)
            queuePlayer.isMuted = true
            queuePlayer.preventsDisplaySleepDuringVideoPlayback = false
            queuePlayer.automaticallyWaitsToMinimizeStalling = true

            looper = AVPlayerLooper(player: queuePlayer, templateItem: item)
            player = queuePlayer
            layer.player = queuePlayer

            if isPlaying {
                queuePlayer.play()
            }
        }

        func teardown() {
            player?.pause()
            looper?.disableLooping()
            looper = nil
            player = nil
            currentURL = nil
        }
    }
}