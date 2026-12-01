import Foundation
import Combine

@MainActor
final class LibraryStore: ObservableObject {
    @Published var recordings: [Recording] = []
    @Published var presets: [SavedPreset] = []
    @Published var profile = SoundProfile.defaults
    @Published var selectedID: UUID?
    @Published var busy = false
    @Published var busyMessage = ""
    @Published var exportProgress: Double?
    @Published var error: String?
    @Published var exportURL: URL?
    @Published var suggestion: EQSuggestion?
    @Published var analysisProgress: Double?
    @Published private(set) var profileBeforeSuggestion: SoundProfile?
    let player = AudioPlayer()
    let directory: URL
    private var subscriptions = Set<AnyCancellable>()
    private var exportTask: Task<URL, Error>?
    private var analysisTask: Task<EQSuggestion, Error>?

    var selected: Recording? { recordings.first { $0.id == selectedID } }

    init() {
        directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Recordings", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let index = directory.appendingPathComponent("library.json")
            if FileManager.default.fileExists(atPath: index.path) {
                recordings = try JSONDecoder().decode([Recording].self, from: Data(contentsOf: index))
            }
        } catch { self.error = "The library could not be opened: \(error.localizedDescription)" }
        if let data = UserDefaults.standard.data(forKey: "soundProfile"), let saved = try? JSONDecoder().decode(SoundProfile.self, from: data) {
            profile = saved
            profile.validate()
        }
        if let data = UserDefaults.standard.data(forKey: "presets"), let saved = try? JSONDecoder().decode([SavedPreset].self, from: data) { presets = saved }
        $profile.dropFirst().sink { [weak self] value in
            self?.player.update(value)
            if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: "soundProfile") }
        }.store(in: &subscriptions)
        if let first = recordings.first { select(first) }
    }

    func changeProfile(_ change: (inout SoundProfile) -> Void) {
        profileBeforeSuggestion = nil
        var next = profile
        change(&next)
        next.validate()
        profile = next
    }

    func select(_ recording: Recording) {
        do {
            try player.load(directory.appendingPathComponent(recording.fileName), profile: profile)
            selectedID = recording.id
            suggestion = nil
            profileBeforeSuggestion = nil
        } catch { self.error = error.localizedDescription }
    }

    func togglePlay() {
        do {
            if player.isPlaying { player.pause() } else { try player.play() }
        } catch { self.error = "Playback could not start: \(error.localizedDescription)" }
    }

    func importFile(_ url: URL) async {
        guard !busy else { return }
        busy = true
        busyMessage = "Importing recording…"
        defer { busy = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let destination = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
        do {
            let recording = try await Task.detached(priority: .userInitiated) {
                do {
                    try FileManager.default.copyItem(at: url, to: destination)
                    let info = try AudioFiles.inspect(destination)
                    return Recording(fileName: destination.lastPathComponent, title: url.deletingPathExtension().lastPathComponent, duration: info.duration, channels: info.channels, sampleRate: info.rate, waveform: info.waveform)
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    throw error
                }
            }.value
            var next = recordings
            next.insert(recording, at: 0)
            do { try saveLibrary(next) } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
            recordings = next
            select(recording)
        } catch { self.error = "Import failed: \(error.localizedDescription)" }
    }

    func remove(_ recording: Recording) {
        let next = recordings.filter { $0.id != recording.id }
        do {
            try saveLibrary(next)
            recordings = next
            if selectedID == recording.id { player.stop(); selectedID = nil }
            try FileManager.default.removeItem(at: directory.appendingPathComponent(recording.fileName))
            if selectedID == nil, let first = recordings.first { select(first) }
        } catch { self.error = "Could not fully remove the recording: \(error.localizedDescription)" }
    }

    func savePreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        presets.append(SavedPreset(name: String(trimmed.prefix(60)), profile: profile))
        persistPresets()
    }

    func removePreset(_ preset: SavedPreset) { presets.removeAll { $0.id == preset.id }; persistPresets() }
    private func persistPresets() {
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: "presets") }
    }
    private func saveLibrary(_ values: [Recording]) throws {
        try JSONEncoder().encode(values).write(to: directory.appendingPathComponent("library.json"), options: .atomic)
    }

    func export(format: AudioExportFormat = .wav) async {
        guard let selected, !busy else { return }
        busy = true
        busyMessage = "Rendering your sound…"
        exportProgress = 0
        player.pause()
        let input = directory.appendingPathComponent(selected.fileName)
        let current = profile
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HushExports", isDirectory: true)
        defer { busy = false; exportProgress = nil; exportTask = nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let output = folder.appendingPathComponent("SleepMixer-\(UUID().uuidString.prefix(8)).\(format.rawValue)")
            let reportProgress: @Sendable (Double) -> Void = { [weak self] value in
                Task { @MainActor [weak self] in
                    guard self?.exportProgress != nil else { return }
                    self?.exportProgress = value
                }
            }
            let task = Task.detached(priority: .userInitiated) {
                do {
                    try await AudioExport.render(input: input, destination: output, profile: current, format: format, progress: reportProgress)
                    try Task.checkCancellation()
                    return output
                } catch {
                    try? FileManager.default.removeItem(at: output)
                    throw error
                }
            }
            exportTask = task
            exportURL = try await task.value
        } catch is CancellationError {
            // Cancellation is an intentional user action.
        } catch { self.error = "Export failed: \(error.localizedDescription)" }
    }

    func analyze() async {
        guard let selected, !busy else { return }
        busy = true
        busyMessage = "Listening to the details…"
        analysisProgress = 0
        suggestion = nil
        let input = directory.appendingPathComponent(selected.fileName)
        let current = profile
        defer { busy = false; analysisProgress = nil; analysisTask = nil }
        do {
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                try AudioAnalyzer.analyze(url: input, recording: selected, profile: current) { value in
                    Task { @MainActor [weak self] in
                        guard self?.analysisProgress != nil else { return }
                        self?.analysisProgress = value
                    }
                }
            }
            analysisTask = task
            let result = try await task.value
            guard !task.isCancelled, selectedID == selected.id else { return }
            suggestion = result
        } catch is CancellationError {
            // Keep the current sound when the user cancels.
        } catch { self.error = "Analysis failed: \(error.localizedDescription)" }
    }

    func applySuggestion(_ result: EQSuggestion) {
        guard result.canApply, result.recordingID == selectedID else { suggestion = nil; return }
        let previous = profile
        changeProfile { next in
            for index in next.bands.indices {
                next.bands[index].gain = result.profile.bands[index].gain
                next.bands[index].frequency = result.profile.bands[index].frequency
            }
            next.rumbleEnabled = result.profile.rumbleEnabled
            next.rumbleFrequency = result.profile.rumbleFrequency
        }
        profileBeforeSuggestion = previous
        player.bypass = false
        player.update(profile)
        suggestion = nil
    }

    func undoSuggestion() {
        guard let previous = profileBeforeSuggestion else { return }
        changeProfile { $0 = previous }
    }

    func cancelAnalysis() { analysisTask?.cancel() }

    func cancelExport() { exportTask?.cancel() }
}
