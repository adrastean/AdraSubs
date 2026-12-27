import SwiftUI

struct KaraokeEditor: View {
    @Binding var line: SubtitleLine
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var boundaries: [Int64] = []
    @State private var effect = "k"

    init(line: Binding<SubtitleLine>) {
        _line = line
        _text = State(initialValue: line.wrappedValue.text)
    }

    private var syllables: [String] { text.components(separatedBy: "|") }
    private var total: Int64 { (line.end - line.start) / 10 }

    var body: some View {
        NavigationStack {
            Form {
                Section("Hece sınırlarını | ile işaretle") {
                    TextField("He|ce", text: $text, axis: .vertical)
                        .autocorrectionDisabled()
                        .onChange(of: text) { _ in boundaries = [] }
                    Button("Süreleri eşit dağıt") {
                        boundaries = (0...syllables.count).map { total * Int64($0) / Int64(syllables.count) }
                    }
                    .disabled(syllables.contains("") || total < syllables.count || text.contains("{\\k"))
                }
                if !boundaries.isEmpty {
                    Picker("Efekt", selection: $effect) {
                        Text("Vurgu").tag("k")
                        Text("Dolgu").tag("kf")
                        Text("Kenar").tag("ko")
                    }
                    ForEach(boundaries.dropLast().indices, id: \.self) { index in
                        VStack(alignment: .leading) {
                            Text("\(syllables[index]) · \((boundaries[index + 1] - boundaries[index]) * 10) ms")
                            if index + 1 < syllables.count {
                                let lower = boundaries[index] + 1
                                let upper = boundaries[index + 2] - 1
                                if lower < upper {
                                    Slider(value: Binding(
                                        get: { Double(boundaries[index + 1]) },
                                        set: { boundaries[index + 1] = Int64($0.rounded()) }
                                    ), in: Double(lower)...Double(upper), step: 1)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Karaoke")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uygula") {
                        line.text = syllables.indices.map { index in
                            let duration = boundaries[index + 1] - boundaries[index]
                            return "{\\\(effect)\(duration)}" + syllables[index]
                        }.joined()
                        dismiss()
                    }
                    .disabled(boundaries.isEmpty)
                }
            }
        }
    }
}
