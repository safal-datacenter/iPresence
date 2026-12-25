import AVFoundation
import Foundation
import Observation

/// Plays a silent, zero-volume loop mixed with other audio (.mixWithOthers)
/// so iOS keeps the Discord Gateway WebSocket alive while Apple Music plays
/// in the background — without requiring any paid entitlements.
@Observable
@MainActor
final class KeepAliveService {
    private(set) var isActive = false

    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var interruptionObserver: NSObjectProtocol?

    func start() {
        guard !isActive else { return }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers]
            )
            try session.setActive(true)

            let engine = AVAudioEngine()
            let playerNode = AVAudioPlayerNode()
            let sampleRate: Double = 44100
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleRate)) else {
                Logger.shared.warn("KeepAlive", "Unable to create silent audio buffer")
                return
            }

            buffer.frameLength = AVAudioFrameCount(sampleRate)
            if let channelData = buffer.floatChannelData?[0] {
                memset(channelData, 0, Int(buffer.frameLength) * MemoryLayout<Float>.size)
            }

            engine.attach(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0.0

            try engine.start()
            playerNode.scheduleBuffer(buffer, at: nil, options: [.loops])
            playerNode.play()

            self.engine = engine
            self.playerNode = playerNode
            self.isActive = true

            registerInterruptionObserver()
            Logger.shared.info("KeepAlive", "Background silent audio keep-alive started")
        } catch {
            Logger.shared.warn("KeepAlive", "Failed to start keep-alive: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard isActive else { return }

        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }

        playerNode?.stop()
        engine?.stop()
        playerNode = nil
        engine = nil
        isActive = false

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        Logger.shared.info("KeepAlive", "Background keep-alive stopped")
    }

    private func registerInterruptionObserver() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }

            if type == .ended {
                Task { @MainActor in
                    guard self.isActive else { return }
                    try? AVAudioSession.sharedInstance().setActive(true)
                    try? self.engine?.start()
                    self.playerNode?.play()
                    Logger.shared.info("KeepAlive", "Resumed after audio interruption")
                }
            }
        }
    }
}
