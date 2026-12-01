import AVFoundation

enum AudioExportFormat: String {
    case wav, mp4
}

enum AudioExport {
    /// Both formats use the same processed render, including pitch, speed and reverb.
    static func render(input: URL, destination: URL, profile: SoundProfile, format: AudioExportFormat,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let intermediate = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".wav")
        var completed = false
        defer {
            try? FileManager.default.removeItem(at: intermediate)
            if !completed { try? FileManager.default.removeItem(at: destination) }
        }
        try Task.checkCancellation()
        if format == .wav {
            try AudioFiles.export(input: input, destination: destination, profile: profile, progress: progress)
        } else {
            try AudioFiles.export(input: input, destination: intermediate, profile: profile) { progress($0 * 0.85) }
            try await encodeMP4(input: intermediate, destination: destination) { progress(0.85 + $0 * 0.15) }
        }
        try Task.checkCancellation()
        completed = true
        progress(1)
    }

    private static func encodeMP4(input: URL, destination: URL,
                                  progress: @escaping @Sendable (Double) -> Void) async throws {
        let file = try AVAudioFile(forReading: input)
        let channels = Int(file.processingFormat.channelCount)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        let asset = AVURLAsset(url: input)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw AudioFailure.unsupported }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AudioFailure.unsupported }
        reader.add(output)
        // A real MPEG-4 container with one AAC audio track; no video is added.
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: min(48_000, max(32_000, file.processingFormat.sampleRate)),
            AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: channels == 1 ? 96_000 : 192_000
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .audio) else { throw AudioFailure.unsupported }
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        writerInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerInput) else { throw AudioFailure.unsupported }
        writer.add(writerInput)
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard writer.startWriting() else { throw writer.error ?? AudioFailure.renderFailed }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else { throw reader.error ?? AudioFailure.renderFailed }
        var lastProgress = -1.0
        while true {
            try Task.checkCancellation()
            let deadline = Date().addingTimeInterval(30)
            while !writerInput.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else { throw writer.error ?? AudioFailure.renderFailed }
                guard Date() < deadline else { throw AudioFailure.renderStalled }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard let sample = output.copyNextSampleBuffer() else { break }
            guard writerInput.append(sample) else { throw writer.error ?? AudioFailure.renderFailed }
            let fraction = min(1, max(0, CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration))
            if fraction - lastProgress >= 0.01 { progress(fraction); lastProgress = fraction }
        }
        guard reader.status == .completed else { throw reader.error ?? AudioFailure.renderFailed }
        writerInput.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? AudioFailure.renderFailed }
    }
}
