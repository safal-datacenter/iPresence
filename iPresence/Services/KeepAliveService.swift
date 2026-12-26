import AVFoundation
import Foundation
import Combine

/// Plays a silent, zero-volume loop mixed with other audio (.mixWithOthers)
/// so iOS keeps iPresence alive while Apple Music plays in the background
/// — without requiring any paid entitlements.
@MainActor
final class KeepAliveService: ObservableObject {
    @Published private(set) var isActive = false

    private let audioQueue = DispatchQueue(label: "com.ipresence.keepalive.audio", qos: .utility)
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var interruptionObserver: NSObjectProtocol?
    private var isStarting = false
    private var generation = 0

    func start() {
        guard !isActive && !isStarting else { return }
        isStarting = true
        generation += 1
        let expectedGeneration = generation

        audioQueue.async { [weak self] in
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
                    try? session.setActive(false, options: .notifyOthersOnDeactivation)
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == expectedGeneration else { return }
                        self.isStarting = false
                        Logger.shared.warn("KeepAlive", "Unable to create silent audio buffer")
                    }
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

                Task { @MainActor [weak self] in
                    guard let self else {
                        playerNode.stop()
                        engine.stop()
                        return
                    }
                    guard self.generation == expectedGeneration else {
                        self.audioQueue.async {
                            playerNode.stop()
                            engine.stop()
                            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                        }
                        return
                    }
                    self.engine = engine
                    self.playerNode = playerNode
                    self.isStarting = false
                    self.isActive = true
                    self.registerInterruptionObserver()
                    Logger.shared.info("KeepAlive", "Background silent audio keep-alive started")
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == expectedGeneration else { return }
                    self.isStarting = false
                    Logger.shared.warn("KeepAlive", "Failed to start keep-alive: \(error.localizedDescription)")
                }
            }
        }
    }

    func stop() {
        guard isActive || isStarting else { return }
        generation += 1
        isStarting = false

        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }

        let currentPlayer = playerNode
        let currentEngine = engine
        playerNode = nil
        engine = nil
        isActive = false

        audioQueue.async {
            currentPlayer?.stop()
            currentEngine?.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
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
                Task { @MainActor [weak self] in
                    guard let self, self.isActive else { return }
                    let expectedGeneration = self.generation
                    let engine = self.engine
                    let playerNode = self.playerNode
                    self.audioQueue.async { [weak self] in
                        try? AVAudioSession.sharedInstance().setActive(true)
                        try? engine?.start()
                        playerNode?.play()
                        Task { @MainActor [weak self] in
                            guard let self, self.generation == expectedGeneration, self.isActive else { return }
                            Logger.shared.info("KeepAlive", "Resumed after audio interruption")
                        }
                    }
                }
            }
        }
    }
}