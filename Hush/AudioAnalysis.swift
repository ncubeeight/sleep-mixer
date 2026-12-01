import Foundation
import AVFoundation
import Accelerate

struct EQSuggestion: Identifiable {
    let id = UUID()
    let recordingID: UUID
    let recordingTitle: String
    let profile: SoundProfile
    let originalProfile: SoundProfile
    let reasons: [String]
    let sampledSeconds: Double
    let totalSeconds: Double
    let canApply: Bool
    let caution: String?

    var coverage: String {
        if totalSeconds <= sampledSeconds + 0.1 {
            return "Analyzed the full \(totalSeconds.clock) recording on your device."
        }
        return "Sampled \(Int(sampledSeconds.rounded())) seconds across this \(totalSeconds.clock) recording on your device."
    }
}

struct SpectrumSummary {
    // Integrated spectral power: rumble, warmth, middle, detail, highs.
    var powers = [Double](repeating: 0, count: 5)
    var widths = [Double](repeating: 1, count: 5)
    var activeBlocks = 0
    var blocks = 0
    var squaredSum: Double = 0
    var sampleCount = 0
    var sampledFrames: Int64 = 0
    var sampleRate: Double = 48000
    var totalFrames: Int64 = 0
    var rmsDB: Double { 10 * log10(max(squaredSum / Double(max(1, sampleCount)), 1e-16)) }
}

enum AnalysisFailure: LocalizedError {
    case unavailable
    var errorDescription: String? { "The frequency analyzer could not start. Please try again." }
}

/// Deterministic, on-device spectral heuristics, not an ASMR response predictor.
/// Long files are sampled in up to twelve evenly distributed two-second sections.
struct AudioAnalyzer {
    static func analyze(url: URL, recording: Recording, profile: SoundProfile,
                        progress: @escaping @Sendable (Double) -> Void) throws -> EQSuggestion {
        let summary = try spectrum(url: url, progress: progress)
        try Task.checkCancellation()
        return suggest(summary: summary, recording: recording, profile: profile)
    }

    static func spectrum(url: URL, progress: @escaping @Sendable (Double) -> Void) throws -> SpectrumSummary {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0 else { throw AudioFailure.emptyFile }
        guard (1...2).contains(format.channelCount), format.sampleRate >= 8000 else { throw AudioFailure.unsupported }
        let size = 4096
        guard let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)) else { throw AnalysisFailure.unavailable }
        defer { vDSP_DFT_DestroySetup(setup) }
        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size - 1))) }
        let zeros = [Float](repeating: 0, count: size)
        var real = zeros
        var outputReal = zeros
        var outputImaginary = zeros
        var summary = SpectrumSummary()
        summary.sampleRate = format.sampleRate
        summary.totalFrames = file.length
        let edges: [Double] = [20, 80, 400, 1500, 5000, 16000].map { min($0, format.sampleRate / 2) }
        for i in 0..<5 {
            summary.widths[i] = edges[i + 1] > edges[i] ? log2(edges[i + 1] / edges[i]) : 0
        }
        let binGroups = (0..<(size / 2)).map { bin -> Int in
            let frequency = Double(bin) * format.sampleRate / Double(size)
            return (0..<5).first { frequency >= edges[$0] && frequency < edges[$0 + 1] } ?? -1
        }
        let sectionFrames = min(file.length, Int64(format.sampleRate * 2))
        let count = min(12, max(1, Int(ceil(Double(file.length) / Double(sectionFrames)))))
        // Short recordings are processed continuously; longer ones get equal coverage.
        let fullScan = file.length <= Int64(format.sampleRate * 24)
        let sections: [(Int64, Int64)] = fullScan ? [(Int64(0), file.length)] : (0..<count).map { index in
            let start = Int64(Double(file.length - sectionFrames) * Double(index) / Double(max(1, count - 1)))
            return (start, sectionFrames)
        }
        let planned = sections.reduce(Int64(0)) { $0 + $1.1 }
        var lastProgress = -1.0
        for (start, length) in sections {
            file.framePosition = start
            var remaining = length
            while remaining > 0 {
                try Task.checkCancellation()
                try file.read(into: buffer, frameCount: AVAudioFrameCount(min(Int64(size), remaining)))
                let frames = Int(buffer.frameLength)
                guard frames > 0, let channels = buffer.floatChannelData else { throw AudioFailure.unsupported }
                for channel in 0..<Int(format.channelCount) {
                    var power: Double = 0
                    for frame in 0..<frames {
                        let sample = Double(channels[channel][frame])
                        guard sample.isFinite else { throw AudioFailure.unsupported }
                        power += sample * sample
                    }
                    summary.squaredSum += power
                    summary.sampleCount += frames
                    summary.blocks += 1
                    // Avoid treating silence and near-silence as evidence for boosting.
                    guard frames >= size / 4, power / Double(frames) >= 1e-7 else { continue }
                    summary.activeBlocks += 1
                    for frame in 0..<size { real[frame] = frame < frames ? channels[channel][frame] * window[frame] : 0 }
                    vDSP_DFT_Execute(setup, real, zeros, &outputReal, &outputImaginary)
                    for bin in 1..<(size / 2) {
                        let group = binGroups[bin]
                        if group >= 0 {
                            let r = Double(outputReal[bin]), i = Double(outputImaginary[bin])
                            summary.powers[group] += r * r + i * i
                        }
                    }
                }
                remaining -= Int64(frames)
                summary.sampledFrames += Int64(frames)
                let fraction = Double(summary.sampledFrames) / Double(planned)
                if fraction - lastProgress >= 0.02 { progress(fraction); lastProgress = fraction }
            }
        }
        progress(1)
        return summary
    }

    static func suggest(summary: SpectrumSummary, recording: Recording, profile: SoundProfile) -> EQSuggestion {
        var proposed = profile
        proposed.validate()
        let total = summary.powers.reduce(0, +)
        let enoughAudio = summary.activeBlocks >= 3 && total > 1e-10 && summary.rmsDB > -70
        guard enoughAudio else {
            return EQSuggestion(recordingID: recording.id, recordingTitle: recording.title,
                                profile: profile, originalProfile: profile,
                                reasons: ["There isn’t enough audible material in the sampled sections for a reliable EQ suggestion. Your current settings have been kept."],
                                sampledSeconds: Double(summary.sampledFrames) / summary.sampleRate,
                                totalSeconds: Double(summary.totalFrames) / summary.sampleRate, canApply: false,
                                caution: "Try a recording with more audible content, or adjust the controls by ear.")
        }
        let densities = zip(summary.powers, summary.widths).map { power, width in width > 0 ? power / width : 0 }
        // Use a relative floor to keep narrow-band or sparse recordings from
        // producing extreme ratios. Ratios are independent of recording loudness.
        let floor = total * 0.01
        func contrast(_ index: Int, _ reference: Double) -> Double {
            10 * log10(max(densities[index], floor) / max(reference, floor))
        }
        let warmth = contrast(1, densities[2])
        let detail = contrast(3, densities[2])
        let high = contrast(4, (densities[2] + densities[3]) / 2)
        let rumbleShare = summary.powers[0] / total
        var gains: [Double] = [0, 0, 0]
        var reasons: [String] = []
        if warmth > 4 {
            gains[0] = -min(4, (warmth - 2) * 0.35)
            reasons.append("Low-end energy is prominent relative to the mids. A small warmth cut may reveal finer textures.")
        } else if warmth < -6 && summary.powers[1] / total > 0.02 {
            gains[0] = min(1.5, (-warmth - 4) * 0.15)
            reasons.append("The low end is light relative to the mids. A restrained warmth boost may add body.")
        } else { reasons.append("The low-end balance doesn’t call for a warmth change.") }
        if detail > 5 {
            gains[1] = -min(3, (detail - 3) * 0.3)
            reasons.append("Upper-mid energy stands out. A gentle detail cut may make close sounds less forward.")
        } else if detail < -5 && summary.powers[3] / total > 0.02 {
            gains[1] = min(1.5, (-detail - 3) * 0.15)
            reasons.append("Whisper-range energy is recessed. A small detail boost may bring out quieter textures.")
        } else { reasons.append("Whisper-range balance doesn’t call for a detail change.") }
        if summary.widths[4] > 0 && high > -6 && summary.powers[4] / total > 0.03 {
            gains[2] = -min(5, max(0.5, (high + 8) * 0.3))
            reasons.append("High-frequency energy is prominent. A soft high-shelf cut may take the edge off bright textures.")
        } else { reasons.append("Highs are already subdued, or this recording has limited high-frequency bandwidth. No high-shelf boost is suggested.") }
        let frequencies: [Double] = [160, 2500, min(7500, summary.sampleRate * 0.4)]
        for index in proposed.bands.indices {
            proposed.bands[index].gain = (gains[index] * 2).rounded() / 2
            proposed.bands[index].frequency = frequencies[index]
        }
        proposed.rumbleEnabled = rumbleShare > 0.08
        proposed.rumbleFrequency = rumbleShare > 0.25 ? 70 : 45
        reasons.append(proposed.rumbleEnabled ? "Sub-bass makes up \(Int((rumbleShare * 100).rounded()))% of the measured band energy. Try the rumble filter; intentional low sounds may also be reduced." : "Little sub-bass buildup was measured. The rumble filter can stay off.")
        proposed.validate() // Preserve the user's allowed frequency and gain ranges.
        let constrained = proposed.bands.indices.contains { index in
            abs(proposed.bands[index].frequency - frequencies[index]) > 0.1 || abs(proposed.bands[index].gain - (gains[index] * 2).rounded() / 2) > 0.1
        }
        if constrained { reasons.append("Some suggested values were limited by your custom Settings ranges.") }
        let sparse = Double(summary.activeBlocks) / Double(max(1, summary.blocks)) < 0.25 || summary.rmsDB < -55
        return EQSuggestion(recordingID: recording.id, recordingTitle: recording.title, profile: proposed,
                            originalProfile: profile, reasons: reasons,
                            sampledSeconds: Double(summary.sampledFrames) / summary.sampleRate,
                            totalSeconds: Double(summary.totalFrames) / summary.sampleRate, canApply: true,
                            caution: sparse ? "The sampled audio is quiet or sparse. Treat this suggestion cautiously and compare by ear." : nil)
    }
}
