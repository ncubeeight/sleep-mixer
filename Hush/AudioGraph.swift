import AVFoundation

/// The same graph is used for playback and export so both paths share settings.
final class AudioGraph {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let timePitch = AVAudioUnitTimePitch()
    let equalizer = AVAudioUnitEQ(numberOfBands: 4)
    let reverb = AVAudioUnitReverb()
    let delay = AVAudioUnitDelay()
    private var appliedSpace: ReverbSpace = .room
    let sampleRate: Double

    init(format: AVAudioFormat) {
        sampleRate = format.sampleRate
        engine.attach(player)
        engine.attach(timePitch)
        engine.attach(equalizer)
        engine.attach(reverb)
        engine.attach(delay)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: equalizer, format: format)
        timePitch.overlap = 8
        engine.connect(equalizer, to: delay, format: format)
        engine.connect(delay, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)
        reverb.loadFactoryPreset(.smallRoom)
    }

    func apply(_ profile: SoundProfile, bypass: Bool = false) {
        timePitch.rate = bypass ? 1 : Float(profile.playbackRate)
        timePitch.pitch = bypass ? 0 : Float(profile.pitchSemitones * 100)
        timePitch.bypass = bypass || (profile.playbackRate == 1 && profile.pitchSemitones == 0)
        let cutoff = equalizer.bands[0]
        cutoff.filterType = .highPass
        cutoff.frequency = Float(profile.rumbleFrequency)
        cutoff.bypass = bypass || !profile.rumbleEnabled
        for (index, band) in profile.bands.enumerated() {
            let filter = equalizer.bands[index + 1]
            filter.filterType = index == 0 ? .lowShelf : (index == 2 ? .highShelf : .parametric)
            // Keep filters below Nyquist even for low sample rate recordings.
            filter.frequency = Float(min(band.frequency, sampleRate * 0.45))
            filter.gain = Float(band.gain)
            filter.bandwidth = Float(band.bandwidth)
            filter.bypass = bypass
        }
        // Keep the same attenuation during A/B comparison. This reserves headroom
        // for positive EQ boosts; it is not a hardware volume limit or a limiter.
        equalizer.globalGain = Float(profile.outputDB - profile.headroomDB)
        if appliedSpace != profile.reverbSpace {
            let preset: AVAudioUnitReverbPreset
            switch profile.reverbSpace { case .room: preset = .smallRoom; case .hall: preset = .mediumHall; case .concertHall: preset = .largeHall }
            reverb.loadFactoryPreset(preset)
            appliedSpace = profile.reverbSpace
        }
        // The UI presents 0–100%; full scale is capped at a 50% wet mix.
        reverb.wetDryMix = bypass ? 0 : Float(min(50, max(0, profile.ambience)))
        delay.delayTime = profile.echoDelay
        delay.feedback = Float(profile.echoFeedback)
        delay.lowPassCutoff = Float(min(6000, sampleRate * 0.45))
        delay.wetDryMix = bypass ? 0 : Float(profile.echoAmount)
    }
}

enum AudioFailure: LocalizedError {
    case unsupported, emptyFile, renderStalled, renderFailed, exportTooLarge
    var errorDescription: String? {
        switch self {
        case .unsupported: return "This file is not supported. Choose a mono or stereo audio file that iOS can decode, such as WAV, M4A, MP3, AIFF, or CAF."
        case .emptyFile: return "This recording contains no audio."
        case .renderStalled: return "Audio export stopped making progress. Please try again."
        case .renderFailed: return "The audio engine could not render this recording."
        case .exportTooLarge: return "This recording is too large for the export renderer. Try a shorter recording."
        }
    }
}

struct AudioFiles {
    static func inspect(_ url: URL) throws -> (duration: Double, channels: Int, rate: Double, waveform: [Float]) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard format.channelCount == 1 || format.channelCount == 2, format.sampleRate >= 8000 else { throw AudioFailure.unsupported }
        guard file.length > 0 else { throw AudioFailure.emptyFile }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { throw AudioFailure.unsupported }
        var peaks = [Float](repeating: 0, count: 96)
        var frame: Int64 = 0
        while frame < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            for n in 0..<Int(buffer.frameLength) {
                let bin = min(95, Int((frame + Int64(n)) * 96 / file.length))
                for channel in 0..<Int(format.channelCount) {
                    let value = abs(data[channel][n])
                    if value.isFinite { peaks[bin] = max(peaks[bin], value) }
                }
            }
            frame += Int64(buffer.frameLength)
        }
        let maximum = max(peaks.max() ?? 0, 0.001)
        return (Double(file.length) / format.sampleRate, Int(format.channelCount), format.sampleRate, peaks.map { $0 / maximum })
    }

    /// Render to a temporary float WAV, then stream into a 16-bit shareable WAV.
    /// Only reduce peaks above -1 dBFS; never boost a quiet recording.
    static func export(input: URL, destination: URL, profile: SoundProfile, progress: @escaping @Sendable (Double) -> Void) throws {
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat
        guard file.length > 0 else { throw AudioFailure.emptyFile }
        let tail = Int64(ceil(format.sampleRate * profile.effectTailSeconds))
        let contentFrames = Int64(ceil(Double(file.length) / profile.playbackRate))
        let outputFrames = contentFrames + tail
        guard Double(outputFrames) * Double(format.channelCount) * 4 < 4_000_000_000 else { throw AudioFailure.exportTooLarge }
        let graph = AudioGraph(format: format)
        graph.apply(profile)
        try graph.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".wav")
        defer {
            graph.player.stop()
            graph.engine.stop()
            try? FileManager.default.removeItem(at: temporary)
        }
        var rendered: AVAudioFile? = try AVAudioFile(forWriting: temporary, settings: format.settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: graph.engine.manualRenderingFormat, frameCapacity: 4096) else { throw AudioFailure.renderFailed }
        graph.player.scheduleFile(file, at: nil)
        try graph.engine.start()
        graph.player.play()
        let latencyFrames = graph.timePitch.bypass ? 0 : Int64(ceil(graph.timePitch.auAudioUnit.latency * format.sampleRate))
        let total = outputFrames + latencyFrames
        var framesToSkip = latencyFrames
        var peak: Float = 0
        var stalled = 0
        var reportedProgress = -1.0
        while graph.engine.manualRenderingSampleTime < total {
            try Task.checkCancellation()
            let count = AVAudioFrameCount(min(4096, total - graph.engine.manualRenderingSampleTime))
            let status = try graph.engine.renderOffline(count, to: buffer)
            switch status {
            case .success:
                guard buffer.frameLength > 0 else { throw AudioFailure.renderStalled }
                stalled = 0
                let skip = min(framesToSkip, Int64(buffer.frameLength))
                if skip > 0 {
                    framesToSkip -= skip
                    let kept = Int(buffer.frameLength) - Int(skip)
                    if let data = buffer.floatChannelData, kept > 0 {
                        for channel in 0..<Int(format.channelCount) {
                            memmove(data[channel], data[channel].advanced(by: Int(skip)), kept * MemoryLayout<Float>.size)
                        }
                    }
                    buffer.frameLength = AVAudioFrameCount(kept)
                }
                if let channels = buffer.floatChannelData {
                    for channel in 0..<Int(format.channelCount) {
                        for n in 0..<Int(buffer.frameLength) {
                            let value = channels[channel][n]
                            guard value.isFinite else { throw AudioFailure.renderFailed }
                            peak = max(peak, abs(value))
                        }
                    }
                }
                if buffer.frameLength > 0 { try rendered?.write(from: buffer) }
                let fraction = 0.8 * Double(graph.engine.manualRenderingSampleTime) / Double(total)
                if fraction - reportedProgress >= 0.01 { progress(fraction); reportedProgress = fraction }
            case .cannotDoInCurrentContext, .insufficientDataFromInputNode:
                stalled += 1
                if stalled > 100 { throw AudioFailure.renderStalled }
            case .error: throw AudioFailure.renderFailed
            @unknown default: throw AudioFailure.renderFailed
            }
        }
        rendered = nil // Finalize the file header before reopening it.
        let raw = try AVAudioFile(forReading: temporary)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ]
        let output = try AVAudioFile(forWriting: destination, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let scale: Float = peak > 0.89125 ? 0.89125 / peak : 1
        while raw.framePosition < raw.length {
            try Task.checkCancellation()
            try raw.read(into: buffer)
            guard buffer.frameLength > 0 else { throw AudioFailure.renderFailed }
            if let channels = buffer.floatChannelData {
                for channel in 0..<Int(format.channelCount) {
                    for n in 0..<Int(buffer.frameLength) { channels[channel][n] *= scale }
                }
            }
            try output.write(from: buffer)
            let fraction = 0.8 + 0.2 * Double(raw.framePosition) / Double(raw.length)
            if fraction - reportedProgress >= 0.01 { progress(fraction); reportedProgress = fraction }
        }
    }
}
