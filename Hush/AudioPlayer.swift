import AVFoundation
import Combine

@MainActor
final class AudioPlayer: ObservableObject {
    @Published var isPlaying = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var bypass = false
    @Published private(set) var loopMode: LoopMode = .off
    @Published private(set) var loopStart: Double = 0
    @Published private(set) var loopEnd: Double = 0
    private var loopScheduler: AudioLoopScheduler?
    private var playingRegion: PlaybackRegion?
    var minimumLoopLength: Double { min(0.25, duration) }
    var seekBounds: ClosedRange<Double> {
        loopMode == .selection ? loopStart...loopEnd : 0...duration
    }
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
        loopMode = .off
        loopStart = 0
        loopEnd = duration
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
        let bounds = seekBounds
        if position < bounds.lowerBound || position >= bounds.upperBound { position = bounds.lowerBound }
        generation = UUID()
        loopScheduler?.cancel(); loopScheduler = nil
        graph.player.stop()
        baseFrame = min(file.length - 1, Int64(position * file.processingFormat.sampleRate))
        let token = generation
        do {
            if loopMode != .off {
                let region = PlaybackRegion(start: bounds.lowerBound, end: bounds.upperBound, sampleRate: file.processingFormat.sampleRate, fileLength: file.length)
                baseFrame = max(region.start, min(region.end - 1, baseFrame))
                playingRegion = region
                let scheduler = try AudioLoopScheduler(player: graph.player, file: file, region: region, startingAt: baseFrame)
                loopScheduler = scheduler
                scheduler.schedule()
            } else {
                playingRegion = nil
                let remaining = file.length - baseFrame
                guard remaining <= Int64(UInt32.max) else { throw AudioFailure.unsupported }
                graph.player.scheduleSegment(file, startingFrame: baseFrame, frameCount: AVAudioFrameCount(remaining), at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.generation == token else { return }
                        self.isPlaying = false
                        self.position = self.duration
                    }
                }
            }
            if !graph.engine.isRunning { try graph.engine.start() }
            graph.player.play()
            isPlaying = true
        } catch {
            loopScheduler?.cancel(); loopScheduler = nil
            graph.player.stop(); isPlaying = false
            throw error
        }
    }

    func setLoopMode(_ mode: LoopMode) throws {
        let resume = isPlaying
        pause()
        loopMode = mode
        position = position.finiteClamped(seekBounds, fallback: seekBounds.lowerBound)
        if resume { try play() }
    }

    func setLoopSelection(start: Double, end: Double) throws {
        let resume = isPlaying
        pause()
        loopEnd = end.finiteClamped(minimumLoopLength...duration, fallback: duration)
        loopStart = start.finiteClamped(0...max(0, loopEnd - minimumLoopLength), fallback: 0)
        position = position.finiteClamped(seekBounds, fallback: seekBounds.lowerBound)
        if resume { try play() }
    }

    func pause() {
        tick()
        generation = UUID()
        loopScheduler?.cancel(); loopScheduler = nil
        graph?.player.stop()
        playingRegion = nil
        isPlaying = false
    }

    func stop() { pause(); position = 0 }

    func seek(to seconds: Double) throws {
        let resume = isPlaying
        pause()
        position = seconds.finiteClamped(seekBounds, fallback: seekBounds.lowerBound)
        if resume { try play() }
    }

    private func tick() {
        guard isPlaying, let graph, let file,
              let time = graph.player.lastRenderTime,
              let played = graph.player.playerTime(forNodeTime: time) else { return }
        let elapsed = Int64(Double(max(0, played.sampleTime)) * file.processingFormat.sampleRate / played.sampleRate)
        let source = playingRegion?.sourceFrame(after: elapsed, startingAt: baseFrame) ?? min(file.length, baseFrame + elapsed)
        position = Double(source) / file.processingFormat.sampleRate
    }
}
