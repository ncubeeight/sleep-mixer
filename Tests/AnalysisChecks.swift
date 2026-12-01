import XCTest
import AVFoundation
@testable import Hush

final class AnalysisChecks: XCTestCase {
    private func fixture(tones: [(Double, Double)], rate: Double = 48000, seconds: Double = 1,
                         channels: UInt32 = 1, inverted: Bool = false) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let frames = Int(rate * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for n in 0..<frames {
            let sample = tones.reduce(0.0) { $0 + $1.1 * sin(2 * .pi * $1.0 * Double(n) / rate) }
            for channel in 0..<Int(channels) {
                buffer.floatChannelData![channel][n] = Float(sample * (inverted && channel == 1 ? -1 : 1))
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    private func suggestion(_ url: URL, profile: SoundProfile = .defaults) throws -> EQSuggestion {
        let recording = Recording(fileName: url.lastPathComponent, title: "Analysis fixture", duration: 1, channels: 1, sampleRate: 48000, waveform: [])
        return try AudioAnalyzer.analyze(url: url, recording: recording, profile: profile, progress: { _ in })
    }

    func testBrightAndRumblingAudioGetDifferentSuggestions() throws {
        let bright = try fixture(tones: [(200, 0.03), (800, 0.08), (2500, 0.08), (8000, 0.25)])
        let bass = try fixture(tones: [(40, 0.25), (160, 0.2), (800, 0.08), (2500, 0.04)])
        defer { try? FileManager.default.removeItem(at: bright); try? FileManager.default.removeItem(at: bass) }
        let a = try suggestion(bright), b = try suggestion(bass)
        XCTAssertTrue(a.canApply && b.canApply)
        XCTAssertLessThan(a.profile.bands[2].gain, 0, "Bright material should get a high-shelf cut")
        XCTAssertFalse(a.profile.rumbleEnabled)
        XCTAssertTrue(b.profile.rumbleEnabled)
        XCTAssertLessThan(b.profile.bands[0].gain, 0)
        XCTAssertEqual(b.profile.bands[2].gain, 0, "Do not boost absent high-frequency content")
        XCTAssertNotEqual(a.profile, b.profile)
    }

    func testSilenceDoesNotSuggestChanges() throws {
        let url = try fixture(tones: [])
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try suggestion(url)
        XCTAssertFalse(result.canApply)
        XCTAssertEqual(result.profile, SoundProfile.defaults)
    }

    func testStereoPhaseAndGainDoNotChangeRecommendations() throws {
        let tones: [(Double, Double)] = [(200, 0.03), (800, 0.08), (2500, 0.08), (8000, 0.25)]
        let mono = try fixture(tones: tones)
        let stereo = try fixture(tones: tones.map { ($0.0, $0.1 * 0.1) }, channels: 2, inverted: true)
        defer { try? FileManager.default.removeItem(at: mono); try? FileManager.default.removeItem(at: stereo) }
        let a = try suggestion(mono), b = try suggestion(stereo)
        XCTAssertTrue(b.canApply, "Opposite-phase stereo must not cancel into silence")
        XCTAssertEqual(a.profile, b.profile, "Recommendations should use balance, not absolute loudness")
    }

    func testRangesAndNonEQSettingsArePreserved() throws {
        let url = try fixture(tones: [(800, 0.03), (8000, 0.25)], rate: 44100)
        defer { try? FileManager.default.removeItem(at: url) }
        var profile = SoundProfile.defaults
        profile.bands[2].gainMin = -1
        profile.bands[2].frequencyMin = 9000
        profile.bands[2].frequency = 10000
        profile.bands[1].bandwidth = 2
        profile.ambience = 12
        profile.outputDB = -15
        let result = try suggestion(url, profile: profile)
        XCTAssertEqual(result.profile.bands[2].gain, -1)
        XCTAssertEqual(result.profile.bands[2].frequency, 9000)
        XCTAssertEqual(result.profile.ambience, 12)
        XCTAssertEqual(result.profile.outputDB, -15)
        XCTAssertEqual(result.profile.bands[1].bandwidth, 2)
        for i in 0..<3 {
            XCTAssertEqual(result.profile.bands[i].gainMin, profile.bands[i].gainMin)
            XCTAssertEqual(result.profile.bands[i].frequencyMax, profile.bands[i].frequencyMax)
            XCTAssertTrue((-5...1.5).contains(result.profile.bands[i].gain))
        }
    }

    func testLongFilesHaveBoundedCoverageAndLowRatesWork() throws {
        let long = try fixture(tones: [(800, 0.1)], rate: 8000, seconds: 30)
        defer { try? FileManager.default.removeItem(at: long) }
        let result = try suggestion(long)
        XCTAssertTrue(result.canApply)
        XCTAssertEqual(result.sampledSeconds, 24, accuracy: 0.01)
        XCTAssertEqual(result.totalSeconds, 30, accuracy: 0.01)
        XCTAssertEqual(result.profile.bands[2].gain, 0)
        XCTAssertTrue(result.profile.bands.allSatisfy { $0.gain.isFinite })
    }

    func testCancellationIsObserved() async throws {
        let url = try fixture(tones: [(800, 0.1)])
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try AudioAnalyzer.spectrum(url: url, progress: { _ in })
        }
        do { try await task.value; XCTFail("Cancellation was ignored") }
        catch is CancellationError { }
    }
}
