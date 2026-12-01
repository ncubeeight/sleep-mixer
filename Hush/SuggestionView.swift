import SwiftUI

struct SuggestionView: View {
    @ObservedObject var store: LibraryStore
    let result: EQSuggestion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Image(systemName: "slider.horizontal.3").font(.largeTitle).foregroundStyle(Palette.mint)
                    Text(result.canApply ? "A softer starting point." : "Keep tuning by ear.")
                        .font(.system(size: 30, weight: .medium, design: .serif))
                    Text(result.recordingTitle).font(.headline)
                    Text(result.coverage).font(.subheadline).foregroundStyle(Palette.muted)
                    if result.canApply {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(result.profile.bands.indices, id: \.self) { index in
                                let band = result.profile.bands[index]
                                let before = result.originalProfile.bands[index]
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(band.title).font(.headline)
                                    Text("Current: \(before.gain.decibels) at \(before.frequency.hertz)").font(.subheadline).foregroundStyle(Palette.muted)
                                    Text("Suggested: \(band.gain.decibels) at \(band.frequency.hertz)").font(.subheadline).foregroundStyle(Palette.mint)
                                }
                                Divider()
                            }
                            Text("Rumble filter: \(result.profile.rumbleEnabled ? result.profile.rumbleFrequency.hertz : "Off")").font(.headline)
                        }.padding(20).card()
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Text("What the analysis found").font(.headline)
                        ForEach(Array(result.reasons.enumerated()), id: \.offset) { _, reason in
                            Text(reason).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let caution = result.caution {
                        Label(caution, systemImage: "info.circle").font(.subheadline).foregroundStyle(Palette.mint)
                    }
                    Text("This is a frequency-balance suggestion, not a prediction of ASMR enjoyment. Your effect ranges, ambience, pitch, speed and output level are preserved. All controls remain editable after applying.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                    if result.canApply {
                        Button {
                            store.applySuggestion(result)
                            dismiss()
                        } label: {
                            Text("Apply suggestion").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 9)
                        }.buttonStyle(.borderedProminent).foregroundStyle(Palette.background)
                    }
                    Button(result.canApply ? "Keep my current settings" : "Back to Studio") { dismiss() }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                }.padding(24)
            }.background(Palette.background)
                .navigationTitle("Suggested EQ").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }.preferredColorScheme(.dark).tint(Palette.mint)
    }
}
