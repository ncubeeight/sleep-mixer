import Foundation
import AVFoundation
import XCTest
@testable import Hush

final class AudioChecks: XCTestCase {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        XCTAssertTrue(condition(), message)
    }

    func testAudioPipeline() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AudioChecks-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var settings = SoundProfile.defaults
        settings.bands[0].frequencyMin = 50_000
        settings.bands[0].frequencyMax = -1
        settings.bands[0].gain = 99
        settings.ambience = 200
        settings.outputDB = .nan
        settings.validate()
        Self.require(settings.bands[0].frequencyMin < settings.bands[0].frequencyMax, "Frequency bounds inverted")
        Self.require(settings.bands[0].gain == settings.bands[0].gainMax, "Gain was not clamped")
        Self.require(settings.ambience == settings.ambienceMax && settings.outputDB.isFinite, "Effect bounds invalid")
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(SoundProfile.self, from: encoded)
        Self.require(decoded == settings, "Settings persistence roundtrip changed values")
        print("PASS: settings bounds and persistence")

        for channelCount: AVAudioChannelCount in [1, 2] {
            let input = directory.appendingPathComponent("input-\(channelCount).wav")
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: channelCount)!
            let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
            source.frameLength = 48000
            for channel in 0..<Int(channelCount) {
                let frequency = channel == 0 ? 200.0 : 3000.0
                for frame in 0..<48000 {
                    source.floatChannelData![channel][frame] = Float(0.3 * sin(2 * Double.pi * frequency * Double(frame) / 48000))
                }
            }
            do { let file = try AVAudioFile(forWriting: input, settings: format.settings); try file.write(from: source) }
            let info = try AudioFiles.inspect(input)
            Self.require(info.duration == 1 && info.channels == channelCount && info.waveform.count == 96, "Import metadata or waveform invalid")
            var flat = SoundProfile.defaults
            flat.bands.indices.forEach { flat.bands[$0].gain = 0 }
            flat.ambience = 0
            flat.rumbleEnabled = false
            flat.outputDB = 0
            let output = directory.appendingPathComponent("flat-\(channelCount).wav")
            try AudioFiles.export(input: input, destination: output, profile: flat, progress: { _ in })
            let file = try AVAudioFile(forReading: output)
            Self.require(file.length == 48000 && file.processingFormat.channelCount == channelCount, "Export changed duration or channel count")
            Self.require(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int == 16, "Output is not 16-bit PCM")
            let rendered = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000)!
            try file.read(into: rendered)
            var error: Float = 0
            for channel in 0..<Int(channelCount) {
                for frame in 0..<48000 { error = max(error, abs(source.floatChannelData![channel][frame] - rendered.floatChannelData![channel][frame])) }
            }
            Self.require(error < 0.001, "Neutral audio changed unexpectedly: \(error)")
            print("PASS: \(channelCount)-channel import and neutral WAV export (max error \(error))")

            var adjusted = flat
            adjusted.bands[0].gain = -12
            adjusted.ambience = 8
            let effected = directory.appendingPathComponent("effect-\(channelCount).wav")
            try AudioFiles.export(input: input, destination: effected, profile: adjusted, progress: { _ in })
            let effectFile = try AVAudioFile(forReading: effected)
            Self.require(effectFile.length == 144000, "Reverb tail duration incorrect")
            let effectedBuffer = AVAudioPCMBuffer(pcmFormat: effectFile.processingFormat, frameCapacity: 144000)!
            try effectFile.read(into: effectedBuffer)
            var difference: Float = 0
            var peak: Float = 0
            for frame in 0..<48000 { difference += abs(effectedBuffer.floatChannelData![0][frame] - rendered.floatChannelData![0][frame]) }
            for channel in 0..<Int(channelCount) {
                for frame in 0..<Int(effectedBuffer.frameLength) { peak = max(peak, abs(effectedBuffer.floatChannelData![channel][frame])) }
            }
            Self.require(difference / 48000 > 0.01, "EQ made no audible signal change")
            Self.require(peak <= 0.892, "Export peak ceiling exceeded")
            print("PASS: \(channelCount)-channel EQ, reverb tail and export ceiling")
        }
        let invalid = directory.appendingPathComponent("invalid.wav")
        try Data("not audio".utf8).write(to: invalid)
        do { _ = try AudioFiles.inspect(invalid); XCTFail("Invalid file accepted") } catch { print("PASS: invalid audio rejected") }
        print("All audio checks passed.")
    }
}
