import AVFoundation
import XCTest
@testable import Hush

final class PlaybackExportChecks: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func tone(in folder: URL, channels: AVAudioChannelCount = 1, rate: Double = 48_000) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString + ".wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let frames = Int(rate * 2)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = buffer.frameCapacity
        for c in 0..<Int(channels) {
            for n in 0..<frames {
                buffer.floatChannelData![c][n] = Float(0.2 * sin(2 * .pi * (c == 0 ? 440 : 660) * Double(n) / rate))
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    private var flat: SoundProfile {
        var p = SoundProfile.defaults
        for i in p.bands.indices { p.bands[i].gain = 0 }
        p.rumbleEnabled = false; p.ambience = 0; p.outputDB = 0
        return p
    }

    private func checkTone(_ url: URL, duration: Double, frequencies: [Double], tolerance: Double = 8) throws {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        XCTAssertEqual(Double(file.length) / rate, duration, accuracy: 0.06)
        XCTAssertEqual(Int(file.processingFormat.channelCount), frequencies.count)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        // Analyze the middle to avoid algorithm/AAC edge transients.
        let start = Int(Double(file.length) * 0.25), end = Int(Double(file.length) * 0.75)
        for c in frequencies.indices {
            let data = buffer.floatChannelData![c]
            var crossings = 0
            var energy: Double = 0
            for n in start..<end {
                if data[n] <= 0 && data[n + 1] > 0 { crossings += 1 }
                energy += Double(data[n] * data[n])
            }
            XCTAssertEqual(Double(crossings) * rate / Double(end - start), frequencies[c], accuracy: tolerance)
            XCTAssertGreaterThan(sqrt(energy / Double(end - start)), 0.02, "Output must contain audible audio")
            let tailStart = max(0, Int(file.length) - Int(rate * 0.15))
            let tailEnd = max(tailStart + 1, Int(file.length) - Int(rate * 0.05))
            var tailEnergy: Double = 0
            for n in tailStart..<tailEnd { tailEnergy += Double(data[n] * data[n]) }
            XCTAssertGreaterThan(sqrt(tailEnergy / Double(tailEnd - tailStart)), 0.01, "Final content was lost")
        }
    }

    func testLegacyProfilesAndPitchSpeedLocks() throws {
        var p = flat
        p.bands[0].gain = 4; p.ambience = 12
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
        for key in ["schemaVersion", "pitchSemitones", "playbackRate", "holdSpeedWhenPitchChanges", "holdPitchWhenSpeedChanges"] { json.removeValue(forKey: key) }
        var bands = json["bands"] as! [[String: Any]]
        for i in bands.indices { bands[i]["gainMax"] = 6 }
        json["bands"] = bands; json["ambienceMax"] = 25
        let migrated = try JSONDecoder().decode(SoundProfile.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(migrated.bands.map(\.gainMax), [24, 24, 24])
        XCTAssertEqual(migrated.ambienceMax, 50)
        XCTAssertEqual(migrated.bands[0].gain, 4); XCTAssertEqual(migrated.ambience, 12)
        XCTAssertEqual(migrated.pitchSemitones, 0); XCTAssertEqual(migrated.playbackRate, 1)
        p.setPitch(5); XCTAssertEqual(p.playbackRate, 1)
        p.setSpeed(1.5); XCTAssertEqual(p.pitchSemitones, 5)
        p = flat; p.holdSpeedWhenPitchChanges = false
        p.setPitch(12); XCTAssertEqual(p.playbackRate, 2, accuracy: 0.0001)
        p.setPitch(-12); XCTAssertEqual(p.playbackRate, 0.5, accuracy: 0.0001)
        p = flat; p.holdPitchWhenSpeedChanges = false
        p.setSpeed(0.5); XCTAssertEqual(p.pitchSemitones, -12, accuracy: 0.0001)
        p.setSpeed(2); XCTAssertEqual(p.pitchSemitones, 12, accuracy: 0.0001)
        p.pitchSemitones = 11; p.playbackRate = 1; p.setSpeed(2)
        XCTAssertEqual(p.pitchSemitones, 12); XCTAssertEqual(p.playbackRate, pow(2, 1.0/12), accuracy: 0.0001)
        XCTAssertEqual(try JSONDecoder().decode(SoundProfile.self, from: JSONEncoder().encode(p)), p)
    }

    func testNinePresetsHaveIntendedEQAndSpeed() {
        XCTAssertEqual(FactoryPreset.all.map(\.title), ["Low & Slow", "Low & Normal", "Fast & Crisp", "Rich bass", "Elevated tenor", "High & Low", "Calm", "Focused", "ASMR"])
        var p = flat
        p.apply(FactoryPreset.all[0]); XCTAssertLessThan(p.playbackRate, 1); XCTAssertLessThan(p.pitchSemitones, 0)
        p.apply(FactoryPreset.all[1]); XCTAssertEqual(p.playbackRate, 1)
        p.apply(FactoryPreset.all[2]); XCTAssertGreaterThan(p.playbackRate, 1); XCTAssertEqual(p.pitchSemitones, 0)
        p.apply(FactoryPreset.all[5]); XCTAssertLessThan(p.bands[1].gain, 0); XCTAssertGreaterThan(p.bands[0].gain, 0); XCTAssertGreaterThan(p.bands[2].gain, 0)
        p.apply(FactoryPreset.all[8]); XCTAssertEqual(p.playbackRate, 1); XCTAssertEqual(p.pitchSemitones, 0)
    }

    func testIndependentPitchAndSpeedWAV() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = try tone(in: dir, channels: 2)
        for (speed, pitch) in [(0.5, 0.0), (2.0, 0.0), (1.0, 12.0), (1.0, -12.0), (1.5, -5.0)] {
            var p = flat; p.playbackRate = speed; p.pitchSemitones = pitch
            let output = dir.appendingPathComponent(UUID().uuidString + ".wav")
            try AudioFiles.export(input: input, destination: output, profile: p, progress: { _ in })
            print("Checking speed \(speed), pitch \(pitch)")
            try checkTone(output, duration: 2 / speed, frequencies: [440, 660].map { $0 * pow(2, pitch / 12) })
        }
    }

    func testMP4ContainsProcessedAACAudioOnly() async throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        for channels: AVAudioChannelCount in [1, 2] {
            let input = try tone(in: dir, channels: channels, rate: channels == 1 ? 24_000 : 48_000)
            let output = dir.appendingPathComponent(UUID().uuidString + ".mp4")
            var p = flat; p.pitchSemitones = -12; p.playbackRate = 0.8
            try await AudioExport.render(input: input, destination: output, profile: p, format: .mp4, progress: { _ in })
            let asset = AVURLAsset(url: output)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            let videos = try await asset.loadTracks(withMediaType: .video)
            XCTAssertEqual(tracks.count, 1); XCTAssertTrue(videos.isEmpty)
            let descriptions = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first)), kAudioFormatMPEG4AAC)
            try checkTone(output, duration: 2.5, frequencies: channels == 1 ? [220] : [220, 330])
        }
    }

    func testReverbSpacesAndFullRange() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = try tone(in: dir)
        var p = flat
        XCTAssertEqual(ReverbSpace.allCases.map(\.suggestedMix), [25, 37.5, 50])
        for space in ReverbSpace.allCases {
            p.selectSpace(space)
            XCTAssertEqual(p.ambience, space.suggestedMix)
            p.ambience = 100
            p.validate()
            XCTAssertEqual(p.ambience, 50, "Full-scale UI must never exceed 50% wet mix")
            let graph = AudioGraph(format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!)
            var unvalidated = p; unvalidated.ambience = 100
            graph.apply(unvalidated)
            XCTAssertEqual(graph.reverb.wetDryMix, 50)
            let output = dir.appendingPathComponent(space.rawValue + ".wav")
            try AudioFiles.export(input: input, destination: output, profile: p, progress: { _ in })
            let file = try AVAudioFile(forReading: output)
            XCTAssertEqual(Double(file.length) / file.processingFormat.sampleRate, 2 + space.tailSeconds, accuracy: 0.001)
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            var peak: Float = 0
            for n in 0..<Int(buffer.frameLength) { let sample = buffer.floatChannelData![0][n]; XCTAssertTrue(sample.isFinite); peak = max(peak, abs(sample)) }
            XCTAssertGreaterThan(peak, 0.01); XCTAssertLessThanOrEqual(peak, 0.892)
        }
        p.ambienceMax = 40; p.selectSpace(.concertHall); XCTAssertEqual(p.ambience, 40)
        XCTAssertEqual(try JSONDecoder().decode(SoundProfile.self, from: JSONEncoder().encode(p)), p)
    }

    func testEchoProducesSpacedDecayingRepeats() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("impulse.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        source.frameLength = 48000
        for n in 0..<48000 { source.floatChannelData![0][n] = n == 4800 ? 0.5 : 0 }
        do { let file = try AVAudioFile(forWriting: input, settings: format.settings); try file.write(from: source) }
        var p = flat; p.echoAmount = 100; p.echoDelay = 0.25; p.echoFeedback = 50
        let output = dir.appendingPathComponent("echo.wav")
        try AudioFiles.export(input: input, destination: output, profile: p, progress: { _ in })
        let file = try AVAudioFile(forReading: output)
        XCTAssertEqual(Double(file.length) / 48000, 1 + p.effectTailSeconds, accuracy: 0.001)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        func peak(around seconds: Double) -> Float {
            let center = Int(seconds * 48000)
            return (max(0, center - 100)..<min(Int(buffer.frameLength), center + 500)).map { abs(buffer.floatChannelData![0][$0]) }.max() ?? 0
        }
        XCTAssertLessThan(peak(around: 0.1), 0.001, "Fully wet echo must omit the dry impulse")
        let first = peak(around: 0.35), second = peak(around: 0.60)
        XCTAssertGreaterThan(first, 0.02); XCTAssertGreaterThan(second, 0.01); XCTAssertLessThan(second, first)
        XCTAssertEqual(try JSONDecoder().decode(SoundProfile.self, from: JSONEncoder().encode(p)), p)
    }

    func testCancelledExportRemovesPartialFiles() async throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = try tone(in: dir)
        let output = dir.appendingPathComponent("cancelled.mp4")
        let p = flat
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await AudioExport.render(input: input, destination: output, profile: p, format: .mp4, progress: { _ in })
        }
        do { try await task.value; XCTFail("Cancelled export succeeded") } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 1)
    }
}
