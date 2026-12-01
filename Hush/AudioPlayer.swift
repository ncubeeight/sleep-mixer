import AVFoundation
import Combine

@MainActor
final class AudioPlayer: ObservableObject {
    @Published var isPlaying = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var bypass = false
    private var graph: AudioGraph?
    private var file: AVAudioFile?
    private var baseFrame: AVAudioFramePosition = 0
    private var generation = UUID()
    private var timer: AnyCancellable?
    private var observers = [NSObjectProtocol]()
    private var profile = SoundProfile.defaults

    init() {
        timer = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.tick()
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pause() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            // Category activation on first Play is not a headphone removal.
            let value = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            if value == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue || value == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue {
                Task { @MainActor in self?.pause() }
            }
        })
    }

    func load(_ url: URL, profile: SoundProfile) throws {
        let next = try AVAudioFile(forReading: url)
        guard next.length > 0, (1...2).contains(next.processingFormat.channelCount) else { throw AudioFailure.unsupported }
        stop()
        graph?.engine.stop()
        let newGraph = AudioGraph(format: next.processingFormat)
        newGraph.apply(profile, bypass: bypass)
        graph = newGraph
        file = next
        self.profile = profile
        duration = Double(next.length) / next.processingFormat.sampleRate
        position = 0
    }

    func update(_ profile: SoundProfile) {
        self.profile = profile
        graph?.apply(profile, bypass: bypass)
    }

    func play() throws {
        guard let graph, let file else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        if position >= duration - 0.01 { position = 0 }
        graph.player.stop()
        baseFrame = min(file.length - 1, Int64(position * file.processingFormat.sampleRate))
        let remaining = file.length - baseFrame
        guard remaining <= Int64(UInt32.max) else { throw AudioFailure.unsupported }
        let token = UUID()
        generation = token
        graph.player.scheduleSegment(file, startingFrame: baseFrame, frameCount: AVAudioFrameCount(remaining), at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.isPlaying = false
                self.position = self.duration
            }
        }
        if !graph.engine.isRunning { try graph.engine.start() }
        graph.player.play()
        isPlaying = true
    }

    func pause() {
        tick()
        generation = UUID()
        graph?.player.stop()
        isPlaying = false
    }

    func stop() { pause(); position = 0 }

    func seek(to seconds: Double) throws {
        let resume = isPlaying
        pause()
        position = seconds.finiteClamped(0...duration, fallback: 0)
        if resume { try play() }
    }

    private func tick() {
        guard isPlaying, let graph, let file,
              let time = graph.player.lastRenderTime,
              let played = graph.player.playerTime(forNodeTime: time) else { return }
        position = min(duration, Double(baseFrame) / file.processingFormat.sampleRate + Double(played.sampleTime) / played.sampleRate)
    }
}
