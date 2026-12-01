import SwiftUI

struct PitchSpeedControls: View {
    @ObservedObject var store: LibraryStore
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionTitle("Pitch & playback speed", subtitle: "Changes are live while your recording plays.")
            labeledSlider("Pitch", value: Binding(get: { store.profile.pitchSemitones }, set: { value in
                store.changeProfile { $0.setPitch(value) }
            }), range: -12...12, display: String(format: "%+.1f semitones", store.profile.pitchSemitones))
            HStack { Text("−12 · lower"); Spacer(); Text("+12 · higher") }.font(.caption).foregroundStyle(Palette.muted)
            Toggle("Keep speed fixed when changing pitch", isOn: Binding(get: { store.profile.holdSpeedWhenPitchChanges }, set: { value in
                store.changeProfile { $0.holdSpeedWhenPitchChanges = value }
            })).font(.subheadline)
            Divider()
            labeledSlider("Playback speed", value: Binding(get: { store.profile.playbackRate }, set: { value in
                store.changeProfile { $0.setSpeed(value) }
            }), range: 0.5...2, display: String(format: "%.2f×", store.profile.playbackRate))
            HStack { Text("0.50× · slower"); Spacer(); Text("2.00× · faster") }.font(.caption).foregroundStyle(Palette.muted)
            Toggle("Keep pitch fixed when changing speed", isOn: Binding(get: { store.profile.holdPitchWhenSpeedChanges }, set: { value in
                store.changeProfile { $0.holdPitchWhenSpeedChanges = value }
            })).font(.subheadline)
            Text("Turn a switch off to move pitch and speed together, like a tape recording. Linked movement stops when either slider reaches its limit.")
                .font(.caption).foregroundStyle(Palette.muted)
            Button("Reset pitch & speed") {
                store.changeProfile { $0.pitchSemitones = 0; $0.playbackRate = 1 }
            }.font(.subheadline)
        }.padding(20).card()
    }
}
