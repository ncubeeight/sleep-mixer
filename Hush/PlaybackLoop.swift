import AVFoundation

enum LoopMode: String, CaseIterable, Identifiable {
    case off, clip, selection
    var id: String { rawValue }
    var title: String { switch self { case .off: return "Off"; case .clip: return "Loop Clip"; case .selection: return "Select Loop" } }
}

/// Source-frame coordinates remain independent of playback speed and pitch.
struct PlaybackRegion: Equatable {
    let start: Int64
    let end: Int64 // Exclusive; avoids duplicating the end sample on every repeat.
    var count: Int64 { end - start }

    init(start: Double, end: Double, sampleRate: Double, fileLength: Int64) {
        let duration = Double(fileLength) / sampleRate
        self.start = min(max(0, fileLength - 1), Int64(start.finiteClamped(0...duration, fallback: 0) * sampleRate))
        self.end = min(fileLength, max(self.start + 1, Int64((end.finiteClamped(0...duration, fallback: duration) * sampleRate).rounded())))
    }

    func sourceFrame(after elapsed: Int64, startingAt first: Int64) -> Int64 {
        start + ((first - start + max(0, elapsed)) % count)
    }
}

/// Short selections use the engine's native buffer loop. Longer recordings
/// stream with three segments queued ahead, without loading the file into RAM.
final class AudioLoopScheduler {
    private let player: AVAudioPlayerNode
    private let file: AVAudioFile
    private let region: PlaybackRegion
    private let firstFrame: Int64
    private let lock = NSLock()
    private let refillQueue = DispatchQueue(label: "SleepMixer.loop-refill", qos: .userInitiated)
    private var active = true
    private let buffer: AVAudioPCMBuffer?

    init(player: AVAudioPlayerNode, file: AVAudioFile, region: PlaybackRegion, startingAt: Int64, bufferLimit: Int64 = 8 * 1024 * 1024) throws {
        guard region.count > 0, region.count <= Int64(UInt32.max) else { throw AudioFailure.unsupported }
        self.player = player; self.file = file; self.region = region
        firstFrame = min(region.end - 1, max(region.start, startingAt))
        let bytes = region.count * Int64(file.processingFormat.channelCount) * 4
        if bytes <= bufferLimit {
            guard let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(region.count)) else { throw AudioFailure.renderFailed }
            file.framePosition = region.start
            try file.read(into: pcm, frameCount: AVAudioFrameCount(region.count))
            guard Int64(pcm.frameLength) == region.count else { throw AudioFailure.renderFailed }
            buffer = pcm
        } else { buffer = nil }
    }

    func schedule() {
        if let buffer {
            if firstFrame != region.start {
                player.scheduleSegment(file, startingFrame: firstFrame, frameCount: AVAudioFrameCount(region.end - firstFrame), at: nil)
            }
            player.scheduleBuffer(buffer, at: nil, options: .loops)
        } else {
            enqueue(start: firstFrame)
            enqueue(start: region.start)
            enqueue(start: region.start)
        }
    }

    func cancel() {
        lock.lock(); active = false; lock.unlock()
    }

    private func enqueue(start: Int64) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        player.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(region.end - start), at: nil, completionCallbackType: .dataConsumed) { [weak self] _ in
            guard let self else { return }
            self.refillQueue.async { [weak self] in
                guard let self else { return }
                self.enqueue(start: self.region.start)
            }
        }
    }
}

extension Double {
    var loopTime: String {
        let tenths = max(0, Int((isFinite ? self : 0) * 10))
        return String(format: "%d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }
}
