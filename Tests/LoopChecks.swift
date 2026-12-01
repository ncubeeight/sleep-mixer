import AVFoundation
import XCTest
@testable import Hush

final class LoopChecks: XCTestCase {
    private func fixture() throws -> (URL, [Float]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        buffer.frameLength = 48000
        let samples = (0..<48000).map { Float($0 % 1009) / 1009 * 0.25 }
        for n in samples.indices { buffer.floatChannelData![0][n] = samples[n]; buffer.floatChannelData![1][n] = -samples[n] }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return (url, samples)
    }

    func testBufferedLoopRepeatsExactSelectionFromSeekPosition() async throws {
        try await checkRender(bufferLimit: 8 * 1024 * 1024)
    }

    func testStreamedLoopRefillsAndCancellationClearsQueue() async throws {
        try await checkRender(bufferLimit: 0)
    }

    private func checkRender(bufferLimit: Int64) async throws {
        let (url, samples) = try fixture(); defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)
        let graph = AudioGraph(format: file.processingFormat)
        var profile = SoundProfile.defaults
        for i in profile.bands.indices { profile.bands[i].gain = 0 }
        profile.rumbleEnabled = false; profile.ambience = 0; profile.outputDB = 0
        graph.apply(profile)
        try graph.engine.enableManualRenderingMode(.offline, format: file.processingFormat, maximumFrameCount: 128)
        let region = PlaybackRegion(start: 0.1, end: 0.2, sampleRate: 48000, fileLength: file.length)
        let first: Int64 = 7200
        let loop = try AudioLoopScheduler(player: graph.player, file: file, region: region, startingAt: first, bufferLimit: bufferLimit)
        loop.schedule()
        try graph.engine.start(); graph.player.play()
        defer { loop.cancel(); graph.player.stop(); graph.engine.stop() }
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 128)!
        var cursor: Int64 = 0
        var maxError: Float = 0
        // More than the initial three queued segments, including a partial first pass.
        while cursor < 24000 {
            let status = try graph.engine.renderOffline(128, to: buffer)
            guard status == .success else { XCTFail("Loop rendering did not progress"); return }
            for n in 0..<Int(buffer.frameLength) {
                let source = Int(region.sourceFrame(after: cursor + Int64(n), startingAt: first))
                maxError = max(maxError, abs(buffer.floatChannelData![0][n] - samples[source]))
                maxError = max(maxError, abs(buffer.floatChannelData![1][n] + samples[source]))
            }
            cursor += Int64(buffer.frameLength)
            // Offline rendering is faster than real time; let the streaming refill queue run.
            if bufferLimit == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
        }
        XCTAssertLessThan(maxError, 0.001, "Loop leaked outside the selection, inserted silence, or duplicated a boundary sample")
        loop.cancel(); graph.player.stop()
        try await Task.sleep(nanoseconds: 10_000_000)
        graph.player.play()
        // The downstream effects retain a short processing buffer after the source
        // stops. Drain it without resetting the player, which would hide a requeue.
        for _ in 0..<32 { _ = try graph.engine.renderOffline(128, to: buffer) }
        _ = try graph.engine.renderOffline(128, to: buffer)
        let remainingPeak = (0..<Int(buffer.frameLength)).map { abs(buffer.floatChannelData![0][$0]) }.max() ?? 0
        XCTAssertLessThan(remainingPeak, 0.001, "Cancelled loop was requeued by a stale callback")
    }

    @MainActor
    func testSelectionBoundsSeekingAndRecordingChange() throws {
        let (url, _) = try fixture(); defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        try player.load(url, profile: .defaults)
        XCTAssertEqual(player.loopMode, .off)
        try player.setLoopSelection(start: 0.2, end: 0.7)
        try player.setLoopMode(.selection)
        try player.seek(to: 0)
        XCTAssertEqual(player.position, 0.2)
        try player.seek(to: 9)
        XCTAssertEqual(player.position, 0.7)
        try player.setLoopSelection(start: 0.95, end: 0.5)
        XCTAssertEqual(player.loopStart, 0.25)
        XCTAssertEqual(player.loopEnd, 0.5)
        try player.setLoopMode(.clip)
        try player.seek(to: 0.8)
        XCTAssertEqual(player.position, 0.8)
        XCTAssertFalse(player.isPlaying)
        try player.setLoopMode(.off)
        XCTAssertEqual(player.loopStart, 0.25, "Turning looping off should retain the selection")
        try player.load(url, profile: .defaults)
        XCTAssertEqual(player.loopMode, .off)
        XCTAssertEqual(player.loopStart, 0)
        XCTAssertEqual(player.loopEnd, 1)
        let tiny = PlaybackRegion(start: 50, end: -1, sampleRate: 48000, fileLength: 1)
        XCTAssertEqual(tiny.count, 1)
        XCTAssertEqual(tiny.sourceFrame(after: 90000, startingAt: 0), 0)
    }
}
