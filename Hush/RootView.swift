import SwiftUI
import UniformTypeIdentifiers

struct Palette {
    static let background = Color(red: 0.035, green: 0.07, blue: 0.075)
    static let surface = Color(red: 0.075, green: 0.12, blue: 0.125)
    static let mint = Color(red: 0.66, green: 0.91, blue: 0.78)
    static let muted = Color(red: 0.57, green: 0.67, blue: 0.65)
}

struct RootView: View {
    @ObservedObject var store: LibraryStore
    @State private var tab = 0
    @State private var importing = false
    @State private var share: ShareItem?

    var body: some View {
        TabView(selection: $tab) {
            StudioView(store: store, importing: $importing)
                .tabItem { Label("Studio", systemImage: "waveform") }.tag(0)
            LibraryView(store: store, importing: $importing, tab: $tab)
                .tabItem { Label("Library", systemImage: "square.stack") }.tag(1)
            SettingsView(store: store)
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }.tag(2)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): Task { await store.importFile(url); if store.selected != nil { tab = 0 } }
            case .failure(let error): store.error = error.localizedDescription
            }
        }
        .alert("Something needs attention", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .onChange(of: store.exportURL) { _, url in if let url { share = ShareItem(url: url); store.exportURL = nil } }
        .sheet(item: $share) { item in ShareSheet(url: item.url) }
        .sheet(item: $store.suggestion) { result in SuggestionView(store: store, result: result) }
        .overlay {
            if store.busy {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 18) {
                        if let progress = store.exportProgress ?? store.analysisProgress {
                            ProgressView(value: progress).tint(Palette.mint)
                        } else { ProgressView().tint(Palette.mint) }
                        Text(store.busyMessage).font(.headline)
                        if store.exportProgress != nil { Button("Cancel export") { store.cancelExport() } }
                        if store.analysisProgress != nil { Button("Cancel analysis") { store.cancelAnalysis() } }
                    }.padding(28).frame(maxWidth: 300).background(Palette.surface, in: RoundedRectangle(cornerRadius: 24))
                }
            }
        }
    }
}

struct StudioView: View {
    @ObservedObject var store: LibraryStore
    @Binding var importing: Bool
    @State private var presetName = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    BrandedHeader()
                    if let recording = store.selected {
                        PlayerCard(store: store, player: store.player, recording: recording)
                        VStack(alignment: .leading, spacing: 12) {
                            Button { Task { await store.analyze() } } label: {
                                Label("Analyze & Suggest EQ", systemImage: "waveform.badge.magnifyingglass")
                                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                            }.buttonStyle(.borderedProminent).foregroundStyle(Palette.background)
                            Text("Find a gentle starting point for this recording. Review it first, then make it yours.")
                                .font(.subheadline).foregroundStyle(Palette.muted)
                            if store.profileBeforeSuggestion != nil {
                                Button("Undo suggestion") { store.undoSuggestion() }.font(.subheadline)
                            }
                        }.padding(20).card()
                    } else {
                        VStack(spacing: 18) {
                            Image(systemName: "waveform.badge.plus").font(.system(size: 42, weight: .ultraLight)).foregroundStyle(Palette.mint)
                            Text("Bring your favorite sounds").font(.title3.weight(.medium))
                            Text("Import a recording from Files, then shape it into your own listening experience.").foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                            Button { importing = true } label: { Label("Import audio", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.borderedProminent).foregroundStyle(Palette.background)
                            Text("WAV · M4A · MP3 · AIFF · CAF").font(.caption).foregroundStyle(Palette.muted)
                        }.padding(24).card()
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        sectionTitle("Find your feeling", subtitle: "Starting points. Make them yours.")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(FactoryPreset.all) { preset in
                                Button {
                                    store.player.bypass = false
                                    store.changeProfile { $0.apply(preset) }
                                } label: {
                                    VStack(spacing: 9) {
                                        Image(systemName: preset.symbol).font(.title3).accessibilityHidden(true)
                                        Text(preset.title).font(.subheadline.weight(.semibold))
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(preset.detail).font(.caption2).foregroundStyle(Palette.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 6).padding(.vertical, 14)
                                    .frame(maxWidth: .infinity, minHeight: 142)
                                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
                                }.buttonStyle(.plain).foregroundStyle(Palette.mint)
                                    .accessibilityLabel(preset.title + ", " + preset.detail)
                                    .accessibilityHint("Applies EQ, ambiance, pitch and playback speed. You can adjust them afterward.")
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 20) {
                        sectionTitle("Shape your sound", subtitle: "Adjust while you listen.")
                        ForEach(store.profile.bands.indices, id: \.self) { index in
                            ToneControl(store: store, index: index)
                            if index < 2 { Divider().overlay(Color.white.opacity(0.06)) }
                        }
                    }.padding(20).card()
                    VStack(alignment: .leading, spacing: 20) {
                        Toggle(isOn: profileBinding(\.rumbleEnabled)) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Rumble filter").font(.headline)
                                Text("Ease low-frequency background noise").font(.caption).foregroundStyle(Palette.muted)
                            }
                        }
                        if store.profile.rumbleEnabled {
                            labeledSlider("Cutoff", value: profileBinding(\.rumbleFrequency), range: store.profile.rumbleMin...store.profile.rumbleMax, display: store.profile.rumbleFrequency.hertz)
                        }
                        Divider()
                        labeledSlider("Room Ambiance", value: profileBinding(\.ambience), range: 0...store.profile.ambienceMax, display: "\(Int(store.profile.ambience * 2))%")
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(ReverbSpace.allCases) { space in
                                Button {
                                    store.changeProfile { $0.selectSpace(space) }
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(space.title).font(.caption.weight(.semibold))
                                        Text(String(format: "%g%%", space.suggestedMix * 2)).font(.caption2)
                                    }.frame(maxWidth: .infinity).padding(.vertical, 10)
                                        .background(store.profile.reverbSpace == space ? Palette.mint.opacity(0.15) : Palette.background, in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain).foregroundStyle(Palette.mint)
                            }
                        }
                        Text("\(store.profile.reverbSpace.title) character · From dry to spacious. Suggestions respect your maximum in Settings.")
                            .font(.caption).foregroundStyle(Palette.muted)
                        Divider()
                        labeledSlider("Echo", value: profileBinding(\.echoAmount), range: 0...100, display: "\(Int(store.profile.echoAmount))%")
                        Text("Distinct repeating sounds. Adjust the time between echoes in Settings.").font(.caption).foregroundStyle(Palette.muted)
                        labeledSlider("Echo decay", value: profileBinding(\.echoFeedback), range: 0...70, display: "\(Int(store.profile.echoFeedback))% repeat")
                        Text("Lower fades faster; higher lets echoes linger. At 0%, you hear a single echo.").font(.caption).foregroundStyle(Palette.muted)
                        Divider()
                        labeledSlider("Output level", value: profileBinding(\.outputDB), range: -24...0, display: store.profile.outputDB.decibels)
                        Text("An extra \(String(format: "%.1f", store.profile.headroomDB)) dB of headroom is reserved for EQ boosts.").font(.caption).foregroundStyle(Palette.muted)
                    }.padding(20).card()
                    PitchSpeedControls(store: store)
                    HStack(spacing: 12) {
                        Button { saving = true } label: { Label("Save preset", systemImage: "bookmark").frame(maxWidth: .infinity).padding(.vertical, 7) }.buttonStyle(.bordered)
                        Menu {
                            Button("WAV · lossless PCM") { Task { await store.export(format: .wav) } }
                            Button("MP4 · AAC audio") { Task { await store.export(format: .mp4) } }
                        } label: {
                            Label("Export audio", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(.vertical, 7)
                        }.buttonStyle(.borderedProminent).foregroundStyle(Palette.background).disabled(store.selected == nil)
                    }
                    Text("Made for your ears. Start at a comfortable headphone volume and tune by feel.").font(.footnote).foregroundStyle(Palette.muted).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                }.padding(20).padding(.bottom, 24)
            }.background(Palette.background).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { importing = true } label: { Image(systemName: "plus") }.accessibilityLabel("Import audio") } }
                .alert("Save this sound", isPresented: $saving) {
                    TextField("Preset name", text: $presetName)
                    Button("Cancel", role: .cancel) { presetName = "" }
                    Button("Save") { store.savePreset(name: presetName); presetName = "" }.disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
        }
    }

    private func profileBinding<T>(_ keyPath: WritableKeyPath<SoundProfile, T>) -> Binding<T> {
        Binding(get: { store.profile[keyPath: keyPath] }, set: { value in store.changeProfile { $0[keyPath: keyPath] = value } })
    }
}

struct ToneControl: View {
    @ObservedObject var store: LibraryStore
    let index: Int
    var band: ToneBand { store.profile.bands[index] }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(band.title).font(.headline)
                    Text(band.subtitle).font(.caption).foregroundStyle(Palette.muted)
                }
                Spacer()
                Text(band.gain.decibels).font(.system(.subheadline, design: .monospaced)).foregroundStyle(Palette.mint)
            }
            Slider(value: Binding(get: { band.gain }, set: { gain in store.changeProfile { $0.bands[index].gain = gain } }), in: band.gainMin...band.gainMax, step: 0.5).accessibilityLabel("\(band.title) gain").accessibilityValue(band.gain.decibels)
            HStack { Text(band.gainMin.decibels); Spacer(); Text(band.frequency.hertz); Spacer(); Text(band.gainMax.decibels) }.font(.caption).foregroundStyle(Palette.muted)
        }
    }
}

struct PlayerCard: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: AudioPlayer
    let recording: Recording
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("NOW IN YOUR STUDIO").font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(Palette.mint)
                    Text(recording.title).font(.title3.weight(.medium)).lineLimit(2)
                    Text("\(recording.channels == 2 ? "Stereo" : "Mono") · \(recording.sampleRate.hertz)").font(.caption).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "headphones").font(.title2).foregroundStyle(Palette.mint)
            }
            Waveform(peaks: recording.waveform, fraction: player.duration > 0 ? player.position / player.duration : 0, selection: player.loopMode == .selection && player.duration > 0 ? (player.loopStart / player.duration)...(player.loopEnd / player.duration) : nil).frame(height: 64).accessibilityHidden(true)
            VStack(spacing: 2) {
                Slider(value: Binding(get: { scrubbing ? scrubPosition : player.position }, set: { scrubPosition = $0 }), in: 0...max(player.duration, 0.01), onEditingChanged: { editing in
                    if editing { scrubPosition = player.position; scrubbing = true }
                    else { scrubbing = false; do { try player.seek(to: scrubPosition) } catch { store.error = error.localizedDescription } }
                }).accessibilityLabel("Playback position")
                HStack { Text((scrubbing ? scrubPosition : player.position).clock); Spacer(); Text(player.duration.clock) }.font(.caption.monospacedDigit()).foregroundStyle(Palette.muted)
                Text("Source position · " + String(format: "%.2f× playback", player.bypass ? 1 : store.profile.playbackRate))
                    .font(.caption).foregroundStyle(Palette.muted)
            }
            HStack(spacing: 24) {
                Button { seek(-15) } label: { Image(systemName: "gobackward.15").font(.title2).frame(width: 44, height: 44) }.accessibilityLabel("Rewind 15 seconds")
                Button { store.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 62, height: 62).background(Palette.mint, in: Circle()).foregroundStyle(Palette.background)
                }.accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { seek(15) } label: { Image(systemName: "goforward.15").font(.title2).frame(width: 44, height: 44) }.accessibilityLabel("Forward 15 seconds")
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity).foregroundStyle(Palette.mint)
            LoopControls(player: player, store: store)
            Picker("Compare sound", selection: $player.bypass) {
                Text("Adjusted").tag(false)
                Text("Original").tag(true)
            }.pickerStyle(.segmented).onChange(of: player.bypass) { _, _ in player.update(store.profile) }
            Text(player.bypass ? "Original uses normal pitch and speed with the same output attenuation. Export uses your adjustments." : "Your adjustments are live. Export saves this sound as a new file.").font(.caption).foregroundStyle(Palette.muted)
        }.padding(22).card()
    }
    private func seek(_ amount: Double) {
        do { try player.seek(to: player.position + amount) } catch { store.error = error.localizedDescription }
    }
}

struct Waveform: View {
    let peaks: [Float]
    let fraction: Double
    var selection: ClosedRange<Double>? = nil
    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let width = size.width / CGFloat(max(1, peaks.count))
                for (index, peak) in peaks.enumerated() {
                    let height = max(3, CGFloat(peak) * size.height)
                    let rect = CGRect(x: CGFloat(index) * width, y: (size.height - height) / 2, width: max(1, width - 2), height: height)
                    let progress = Double(index) / Double(max(1, peaks.count))
                    let inside = selection?.contains(progress) ?? true
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Palette.mint.opacity(inside ? (progress <= fraction ? 1 : 0.35) : 0.08)))
                }
                if let selection {
                    let rect = CGRect(x: size.width * selection.lowerBound, y: 0, width: size.width * (selection.upperBound - selection.lowerBound), height: size.height)
                    context.stroke(Path(rect), with: .color(Palette.mint.opacity(0.8)), lineWidth: 1)
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

func sectionTitle(_ title: String, subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.title3.weight(.semibold))
        Text(subtitle).font(.subheadline).foregroundStyle(Palette.muted)
    }
}

func labeledSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, display: String) -> some View {
    VStack(spacing: 8) {
        HStack { Text(title).font(.subheadline); Spacer(); Text(display).font(.subheadline.monospacedDigit()).foregroundStyle(Palette.mint) }
        Slider(value: value, in: range).accessibilityLabel(title).accessibilityValue(display)
    }
}

extension View {
    func card() -> some View {
        background(Palette.surface, in: RoundedRectangle(cornerRadius: 24)).overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.white.opacity(0.055)))
    }
}

struct ShareItem: Identifiable { let id = UUID(); let url: URL }
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
