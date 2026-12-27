import SwiftUI

struct KaraokeEditor: View {
    @ObservedObject var model: PlayerViewModel
    @Binding var line: SubtitleLine
    @Environment(\.dismiss) private var dismiss
    @State private var track: KaraokeTrack
    @State private var selected = 0
    @State private var splitting = false
    @State private var original: String
    @State private var applied = false

    init(model: PlayerViewModel, line: Binding<SubtitleLine>) {
        self.model = model
        _line = line
        _original = State(initialValue: line.wrappedValue.text)
        _track = State(initialValue: KaraokeTrack(line.wrappedValue))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let url = model.videoURL {
                    AudioTimeline(model: model, line: $line, url: url, karaoke: $track)
                }
                if track.parts.indices.contains(selected) {
                    syllableStrip
                    controls
                    if splitting { splitChoices }
                } else {
                    Text("Önce satıra metin ekleyin.")
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Karaoke")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uygula") {
                        applied = true
                        line.text = track.text
                        dismiss()
                    }
                    .disabled(track.parts.isEmpty)
                }
            }
            .onChange(of: track.text) { line.text = $0 }
            .onDisappear {
                model.pause()
                if !applied { line.text = original }
            }
        }
    }

    private var syllableStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(track.parts.indices, id: \.self) { index in
                        let part = track.parts[index]
                        Button {
                            selected = index
                            splitting = false
                            play(index)
                        } label: {
                            VStack(spacing: 4) {
                                Text(part.text.isEmpty ? "∅" : part.text)
                                Text("\(part.duration * 10) ms").font(.caption.monospacedDigit())
                            }
                            .padding(10)
                            .background(index == selected ? Color.mint.opacity(0.25) : Color.gray.opacity(0.15),
                                        in: RoundedRectangle(cornerRadius: 8))
                        }
                        .id(index)
                    }
                }
            }
            .onChange(of: selected) { proxy.scrollTo($0, anchor: .center) }
        }
    }

    private var controls: some View {
        let times = track.boundaries
        return VStack(spacing: 12) {
            HStack {
                Button("Böl") { splitting.toggle() }.disabled(track.splitPoints(selected).isEmpty)
                Button("Sonrakiyle birleştir") {
                    track.join(selected)
                    splitting = false
                }
                .disabled(selected + 1 >= track.parts.count)
                Spacer()
                Button { play(selected) } label: { Image(systemName: "play.fill") }
                    .accessibilityLabel("Heceyi oynat")
            }
            Picker("Efekt", selection: $track.parts[selected].effect) {
                Text("Vurgu").tag("k")
                Text("Dolgu").tag("kf")
                Text("Dolgu (K)").tag("K")
                Text("Kenar").tag("ko")
            }
            .pickerStyle(.segmented)
            if selected + 1 < track.parts.count {
                let lower = times[selected]
                let upper = times[selected + 2]
                if lower < upper {
                    Slider(value: Binding(
                        get: { Double(track.boundaries[selected + 1]) },
                        set: { track.moveBoundary(selected + 1, to: Int64($0.rounded())) }
                    ), in: Double(lower)...Double(upper), step: 1)
                    .accessibilityLabel("Hece bitişi")
                }
            }
            HStack {
                Button("Satırı dinle") { model.playSelection(from: line.start, to: line.end) }
                Spacer()
                Button("Durdur", action: model.pause).disabled(!model.isPlaying)
            }
        }
    }

    private var splitChoices: some View {
        let text = track.parts[selected].text
        return ScrollView {
            ForEach(track.splitPoints(selected), id: \.self) { point in
                Button(String(text[..<point]) + " │ " + String(text[point...])) {
                    track.split(selected, at: point)
                    splitting = false
                }
                .frame(minHeight: 40)
            }
        }
    }

    private func play(_ index: Int) {
        let times = track.boundaries
        model.playSelection(from: line.start + times[index] * 10, to: line.start + times[index + 1] * 10)
    }
}
