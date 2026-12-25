import MediaPlayer
import SwiftUI

struct NowPlayingView: View {
    @Environment(RPCController.self) private var controller
    let onOpenSetup: () -> Void

    private var connectionColor: Color {
        switch controller.gateway.connectionState {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .failed: return .red
        case .disconnected: return .secondary
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    statusHeaderCard

                    if controller.musicMonitor.authorizationStatus != .authorized {
                        musicPermissionCard
                    }

                    discordPreviewCard

                    actionButtons

                    infoFooter
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("iPresence")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onOpenSetup()
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("Setup Guide")
                }
            }
        }
    }

    private var statusHeaderCard: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(connectionColor)
                .frame(width: 12, height: 12)
                .overlay {
                    if controller.gateway.connectionState.isConnected {
                        Circle()
                            .stroke(connectionColor.opacity(0.35), lineWidth: 5)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(controller.gateway.connectionState.shortLabel)
                    .font(.headline)

                switch controller.gateway.connectionState {
                case .connected(let username, let displayName, _):
                    Text("\(displayName) (@\(username))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .failed(let message):
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                case .reconnecting:
                    Text("Retrying Discord Gateway automatically…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .connecting:
                    Text("Opening WebSocket to Discord…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .disconnected:
                    Text(controller.hasSavedToken ? "Ready to broadcast Apple Music" : "Add your Discord token in Settings")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if controller.keepAlive.isActive {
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
            Text("Grant Media & Apple Music access so iPresence can read the song title, artist, album, and playback progress.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                Task {
                    await controller.musicMonitor.requestAuthorization()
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
                    .tracking(0.6)
                Spacer()
                if let track = controller.musicMonitor.currentTrack {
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

            if let track = controller.musicMonitor.currentTrack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("LISTENING TO \(controller.settings.resolvedPresenceName(for: track).uppercased())")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.75))

                    HStack(spacing: 14) {
                        artworkThumbnail(for: track)
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .lineLimit(2)

                            Text(controller.settings.resolvedState(for: track))
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)

                            if !track.album.isEmpty && controller.settings.stateFormatStyle == .artistOnly {
                                Text(track.album)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if controller.settings.showTimestamps && track.duration > 0 {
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
                    Text("Start a song in Apple Music to see your live Discord Rich Presence preview here.")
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
        if let localImage = controller.musicMonitor.localArtworkImage {
            Image(uiImage: localImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else if let url = track.artworkURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    placeholderArtwork
                }
            }
        } else {
            placeholderArtwork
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
                if !controller.hasSavedToken {
                    onOpenSetup()
                } else {
                    controller.toggleConnection()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: primaryButtonIcon)
                    Text(primaryButtonTitle)
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.gateway.connectionState.isConnected ? .red : .accentColor)

            if controller.gateway.connectionState.isConnected {
                Button {
                    controller.musicMonitor.refreshNowPlaying(notify: false)
                    controller.pushCurrentPresence()
                } label: {
                    Label("Force Refresh Presence", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var primaryButtonTitle: String {
        switch controller.gateway.connectionState {
        case .disconnected, .failed:
            return controller.hasSavedToken ? "Connect to Discord" : "Set Up Discord Connection"
        case .connecting, .reconnecting:
            return "Cancel Connection"
        case .connected:
            return "Disconnect"
        }
    }

    private var primaryButtonIcon: String {
        switch controller.gateway.connectionState {
        case .disconnected, .failed:
            return "bolt.fill"
        case .connecting, .reconnecting:
            return "xmark.circle.fill"
        case .connected:
            return "stop.circle.fill"
        }
    }

    private var infoFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.secondary)
            Text("No paid entitlements required. Your Discord token is stored exclusively in the iOS Keychain on this device.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }
}
