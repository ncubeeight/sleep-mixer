import SwiftUI

struct LibraryView: View {
    @ObservedObject var store: LibraryStore
    @Binding var importing: Bool
    @Binding var tab: Int
    @State private var deleting: Recording?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { importing = true } label: { Label("Import from Files", systemImage: "plus.circle.fill").padding(.vertical, 8) }
                }
                Section("Your recordings") {
                    if store.recordings.isEmpty {
                        ContentUnavailableView("A quiet beginning", systemImage: "waveform", description: Text("Your imported audio will appear here. Originals are kept unchanged."))
                    }
                    ForEach(store.recordings) { recording in
                        Button {
                            store.select(recording)
                            tab = 0
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: store.selectedID == recording.id ? "waveform.circle.fill" : "waveform.circle").font(.largeTitle).foregroundStyle(Palette.mint)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(recording.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                                    Text("\(recording.duration.clock) · \(recording.channels == 2 ? "Stereo" : "Mono")").font(.subheadline).foregroundStyle(Palette.muted)
                                }
                            }.padding(.vertical, 6)
                        }.swipeActions {
                            Button(role: .destructive) { deleting = recording } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
                Section {
                    Text("Audio is copied into Sleep Mixer on this device. No account, upload, or microphone access is required.").font(.footnote).foregroundStyle(Palette.muted)
                }
            }.scrollContentBackground(.hidden).background(Palette.background).navigationTitle("Library")
                .confirmationDialog("Remove this recording from Sleep Mixer?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                    Button("Remove recording", role: .destructive) { if let deleting { store.remove(deleting) }; deleting = nil }
                } message: { Text("The original file in Files will not be changed.") }
        }
    }
}
