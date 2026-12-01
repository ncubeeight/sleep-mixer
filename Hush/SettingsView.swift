import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: LibraryStore
    @State private var resetting = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Your sound, your boundaries.").font(.title2.weight(.medium))
                    Text("Choose the frequencies and adjustment ranges behind each Studio control. Changes apply immediately and are saved on this device.").foregroundStyle(Palette.muted)
                }
                ForEach(store.profile.bands.indices, id: \.self) { index in
                    BandSettings(store: store, index: index)
                }
                Section("Rumble filter range") {
                    labeledSlider("Minimum cutoff", value: profileBinding(\.rumbleMin), range: 20...190, display: store.profile.rumbleMin.hertz)
                    labeledSlider("Maximum cutoff", value: profileBinding(\.rumbleMax), range: (store.profile.rumbleMin + 10)...300, display: store.profile.rumbleMax.hertz)
                    Text("High-pass filter: reduces content below the selected cutoff.").font(.caption).foregroundStyle(Palette.muted)
                }
                Section("Ambience range") {
                    labeledSlider("Maximum ambiance", value: profileBinding(\.ambienceMax), range: 1...50, display: "\(Int(store.profile.ambienceMax * 2))%")
                }
                Section("Echo timing & repeats") {
                    labeledSlider("Echo spacing", value: profileBinding(\.echoDelay), range: 0.05...1, display: "\(Int(store.profile.echoDelay * 1000)) ms")
                    labeledSlider("Repeat strength", value: profileBinding(\.echoFeedback), range: 0...70, display: "\(Int(store.profile.echoFeedback))%")
                    Text("Longer spacing separates the echoes. Repeat strength controls how much of each echo feeds the next; 0% gives a single echo.").font(.caption).foregroundStyle(Palette.muted)
                }
                Section {
                    if store.presets.isEmpty { Text("Save a sound from Studio to find it here.").foregroundStyle(Palette.muted) }
                    ForEach(store.presets) { preset in
                        Button {
                            store.changeProfile { $0 = preset.profile }
                        } label: { Label(preset.name, systemImage: "bookmark.fill").padding(.vertical, 5) }
                            .swipeActions { Button("Delete", role: .destructive) { store.removePreset(preset) } }
                    }
                } header: { Text("Saved presets") } footer: { Text("Saved presets restore the complete profile, including all frequency and effect ranges.") }
                Section("Export & listening") {
                    Label("WAV or MP4 (AAC audio)", systemImage: "waveform")
                    Text("Both formats include EQ, rumble filtering, pitch, speed, output level, reverb and echo. Speed changes the export duration. Reverb and echo add a decay tail. WAV preserves the original sample rate; MP4 uses AAC audio at up to 48 kHz and has no video track. Peaks above −1 dBFS are reduced; quiet recordings are never automatically boosted.").font(.footnote).foregroundStyle(Palette.muted)
                    Text("EQ boost headroom is applied during playback and export. This is not a volume limiter. Your iPhone and headphone volume still control listening loudness.").font(.footnote).foregroundStyle(Palette.muted)
                    Text("Presets are subjective starting points, not a promise of a particular ASMR response.").font(.footnote).foregroundStyle(Palette.muted)
                }
                Section("About Sleep Mixer") {
                    Link("Privacy policy", destination: URL(string: "https://ncubeeight.github.io/sleep-mixer/privacy/")!)
                    Link("Support", destination: URL(string: "https://ncubeeight.github.io/sleep-mixer/support/")!)
                }
                Section {
                    Button("Restore default sound & ranges", role: .destructive) { resetting = true }
                } footer: { Text("Sleep Mixer · A quieter kind of audio studio") }
            }.scrollContentBackground(.hidden).background(Palette.background).navigationTitle("Settings")
                .confirmationDialog("Restore the default sound and ranges?", isPresented: $resetting, titleVisibility: .visible) {
                    Button("Restore defaults", role: .destructive) { store.changeProfile { $0 = .defaults } }
                } message: { Text("Your recordings and saved presets will stay in your library.") }
        }
    }
    private func profileBinding(_ keyPath: WritableKeyPath<SoundProfile, Double>) -> Binding<Double> {
        Binding(get: { store.profile[keyPath: keyPath] }, set: { value in store.changeProfile { $0[keyPath: keyPath] = value } })
    }
}

struct BandSettings: View {
    @ObservedObject var store: LibraryStore
    let index: Int
    var band: ToneBand { store.profile.bands[index] }
    var body: some View {
        Section {
            labeledSlider("Frequency", value: binding(\.frequency), range: band.frequencyMin...band.frequencyMax, display: band.frequency.hertz)
            DisclosureGroup("Customize ranges") {
                labeledSlider("Minimum frequency", value: binding(\.frequencyMin), range: 20...17_900, display: band.frequencyMin.hertz)
                labeledSlider("Maximum frequency", value: binding(\.frequencyMax), range: (band.frequencyMin + 10)...18_000, display: band.frequencyMax.hertz)
                labeledSlider("Minimum gain", value: binding(\.gainMin), range: -18...(-0.5), display: band.gainMin.decibels)
                labeledSlider("Maximum gain", value: binding(\.gainMax), range: 0...24, display: band.gainMax.decibels)
            }
            if index == 1 {
                labeledSlider("Bandwidth", value: binding(\.bandwidth), range: 0.1...4, display: String(format: "%.1f octaves", band.bandwidth))
            }
        } header: { Text(band.title) } footer: {
            Text(index == 0 ? "Low shelf: changes the warmth below this frequency." : (index == 1 ? "Bell filter: changes detail around this frequency." : "High shelf: negative gain softens highs above this frequency."))
        }
    }
    private func binding(_ keyPath: WritableKeyPath<ToneBand, Double>) -> Binding<Double> {
        Binding(get: { band[keyPath: keyPath] }, set: { value in store.changeProfile { $0.bands[index][keyPath: keyPath] = value } })
    }
}
