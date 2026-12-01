import SwiftUI

struct LoopControls: View {
    @ObservedObject var player: AudioPlayer
    @ObservedObject var store: LibraryStore
    @State private var start: Double = 0
    @State private var end: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Loop playback").font(.subheadline.weight(.semibold))
            Picker("Loop playback", selection: Binding(get: { player.loopMode }, set: { mode in
                perform { try player.setLoopMode(mode) }
                syncSelection()
            })) {
                ForEach(LoopMode.allCases) { mode in Text(mode.title).tag(mode) }
            }.pickerStyle(.segmented)
            if player.loopMode == .selection {
                endpoint("Loop start", value: Binding(get: { start }, set: { start = min($0, max(0, end - player.minimumLoopLength)) }))
                endpoint("Loop end", value: Binding(get: { end }, set: { end = max($0, start + player.minimumLoopLength) }))
                HStack {
                    Button("Set start here") {
                        start = min(player.position, max(0, end - player.minimumLoopLength)); applySelection()
                    }
                    Spacer()
                    Button("Set end here") {
                        end = max(player.position, start + player.minimumLoopLength); applySelection()
                    }
                }.font(.caption).buttonStyle(.bordered)
                Text("Repeats \(player.loopStart.loopTime)–\(player.loopEnd.loopTime) · \((player.loopEnd - player.loopStart).loopTime) selected")
                    .font(.caption.monospacedDigit()).foregroundStyle(Palette.mint)
            }
            if player.loopMode != .off {
                Text("Loops repeat during playback. Exports contain the full recording once.")
                    .font(.caption).foregroundStyle(Palette.muted)
            }
        }
        .onAppear { syncSelection() }
        .onChange(of: player.duration) { _, _ in syncSelection() }
        .onChange(of: player.loopStart) { _, _ in syncSelection() }
        .onChange(of: player.loopEnd) { _, _ in syncSelection() }
    }

    private func endpoint(_ title: String, value: Binding<Double>) -> some View {
        VStack(spacing: 6) {
            HStack { Text(title); Spacer(); Text(value.wrappedValue.loopTime).monospacedDigit() }
                .font(.caption).foregroundStyle(Palette.muted)
            Slider(value: value, in: 0...max(0.001, player.duration), onEditingChanged: { editing in
                if !editing { applySelection() }
            }).disabled(player.duration <= player.minimumLoopLength)
                .accessibilityLabel(title).accessibilityValue(value.wrappedValue.loopTime)
        }
    }

    private func applySelection() { perform { try player.setLoopSelection(start: start, end: end) }; syncSelection() }
    private func syncSelection() { start = player.loopStart; end = player.loopEnd }
    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { store.error = error.localizedDescription }
    }
}
