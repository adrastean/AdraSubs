import SwiftUI

struct KaraokeEditor: View {
    @ObservedObject var model: PlayerViewModel
    @Binding var line: SubtitleLine
    @Environment(\.dismiss) private var dismiss
    @State private var track: KaraokeTrack
    @State private var selected = 0
    @State private var splitting = false
    @State private var preset = -1
    private var previewText: String? {
        preset < 0 ? track.text : KaraokeTemplate.render(KaraokeTemplate.presets[preset], track: track)
    }
    @State private var original: String
    @State private var applied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: PlayerViewModel, line: Binding<SubtitleLine>) {
        self.model = model
        _line = line
        _original = State(initialValue: line.wrappedValue.text)
        _track = State(initialValue: KaraokeTrack(line.wrappedValue))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let url = model.videoURL {
                        AudioTimeline(model: model, line: $line, url: url, karaoke: $track)
                    }
                    if track.parts.indices.contains(selected) {
                        HStack {
                            Text(ui("Hece \(selected + 1) / \(track.parts.count)", "Syllable \(selected + 1) / \(track.parts.count)")).font(.headline)
                            Spacer()
                            Text(SubtitleLine.timestamp(line.end - line.start)).monospacedDigit()
                        }
                        syllableStrip
                        Picker(ui("Şablon", "Template"), selection: $preset) {
                            Text(ui("Hece ayarları", "Per syllable")).tag(-1)
                            ForEach(KaraokeTemplate.presets.indices, id: \.self) { index in
                                Text(effectName(index)).tag(index)
                            }
                        }
                        if previewText == nil { Text(ui("Satır çok uzun", "Line too long")) }
                        controls
                    } else {
                        Text(ui("Önce satıra metin ekleyin."))
                    }
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Karaoke")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ui("İptal")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Uygula")) {
                        applied = true
                        line.text = previewText ?? track.text
                        dismiss()
                    }
                    .disabled(track.parts.isEmpty || previewText == nil)
                }
            }
            .onChange(of: previewText) { if let text = $0 { line.text = text } }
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
                    ForEach(Array(track.parts.enumerated()), id: \.offset) { index, part in
                        Button {
                            selected = index
                            splitting = false
                            play(index)
                        } label: {
                            VStack(spacing: 4) {
                                let clean = ASSOverrides.blocks(part.text).filter { !$0.1 }.map { $0.0 }.joined()
                                Text(clean.isEmpty ? "∅" : clean).font(.headline)
                                Text("\(part.duration * 10) ms").font(.caption.monospacedDigit())
                            }
                            .padding(12).frame(minWidth: 66, minHeight: 62)
                            .foregroundStyle(index == selected ? Color.white : Color.primary)
                            .background(index == selected ? Color.indigo : Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 8))
                        }
                        .id(index)
                    }
                }
            }
            .onChange(of: selected) { value in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(value, anchor: .center) }
            }
        }
    }

    private var controls: some View {
        let index = selected
        let times = track.boundaries
        let effect = track.parts[index].effect
        return VStack(spacing: 16) {
            HStack {
                Button { splitting.toggle() } label: {
                    Label(ui("Böl"), systemImage: "scissors").frame(maxWidth: .infinity, minHeight: 36)
                }.disabled(track.splitPoints(index).isEmpty)
                Button {
                    track.join(index)
                    splitting = false
                } label: {
                    Label(ui("Birleştir"), systemImage: "arrow.left.and.right").frame(maxWidth: .infinity, minHeight: 36)
                }.disabled(index + 1 >= track.parts.count)
            }.buttonStyle(.bordered)
            if splitting { splitChoices }
            Picker(ui("Efekt"), selection: Binding(get: { effect }, set: { value in
                if track.parts.indices.contains(index) { track.parts[index].effect = value }
            })) {
                Text(ui("Vurgu")).tag("k")
                Text(ui("Dolgu")).tag("kf")
                Text(ui("Dolgu K")).tag("K")
                Text(ui("Kenar")).tag("ko")
            }
            .pickerStyle(.segmented)
            .disabled(preset >= 0)
            if index + 1 < track.parts.count {
                let lower = times[index]
                let upper = times[index + 2]
                if lower < upper {
                    VStack {
                        HStack {
                            boundaryButton(index, -1)
                            Spacer()
                            Text(ui("Hece · \(track.parts[index].duration * 10) ms", "Syllable · \(track.parts[index].duration * 10) ms")).monospacedDigit()
                            Spacer()
                            boundaryButton(index, 1)
                        }
                        Slider(value: Binding(
                            get: { Double(times[index + 1]) },
                            set: { track.moveBoundary(index + 1, to: Int64($0.rounded())) }
                        ), in: Double(lower)...Double(upper), step: 1)
                        .accessibilityLabel(ui("Hece bitişi"))
                    }
                    .padding()
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            HStack {
                Button { play(index) } label: {
                    Label(ui("Hece"), systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 36)
                }
                Button { model.playSelection(from: line.start, to: line.end) } label: {
                    Label(ui("Satır"), systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 36)
                }
                Button(action: model.pause) {
                    Image(systemName: "stop.fill").frame(minWidth: 36, minHeight: 36)
                }.disabled(!model.isPlaying).accessibilityLabel(ui("Durdur"))
            }.buttonStyle(.borderedProminent)
        }
    }

    private func boundaryButton(_ index: Int, _ direction: Int64) -> some View {
        NudgeButton(direction: direction, title: ui("Hece süresi")) { step in
            guard index + 1 < track.parts.count else { return }
            track.moveBoundary(index + 1, to: track.boundaries[index + 1] + direction * step / 10)
        }.frame(width: 48, height: 48)
    }

    private var splitChoices: some View {
        let text = track.parts[selected].text
        return VStack {
            ForEach(track.splitPoints(selected), id: \.self) { point in
                Button(String(text[..<point]) + " │ " + String(text[point...])) {
                    track.split(selected, at: point)
                    splitting = false
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func play(_ index: Int) {
        guard track.parts.indices.contains(index) else { return }
        let times = track.boundaries
        model.playSelection(from: line.start + times[index] * 10, to: line.start + times[index + 1] * 10)
    }
}
