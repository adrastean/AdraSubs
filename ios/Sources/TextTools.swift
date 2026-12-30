import SwiftUI

struct TextTools: View {
    @ObservedObject var model: PlayerViewModel
    @State var selection: Set<Int>
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var replacement = ""
    @State private var exact = false
    @State private var regex = false
    @State private var skipTags = true
    @State private var position = 0

    private var lines: [SubtitleLine] {
        model.document.lines.filter { selection.isEmpty || selection.contains($0.id) }
    }

    private var options: String.CompareOptions { exact ? [] : .caseInsensitive }

    private func blocks(_ text: String) -> [(String, Bool)] {
        skipTags ? ASSOverrides.blocks(text) : [(text, false)]
    }

    private var expression: NSRegularExpression? {
        guard regex, !query.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: query, options: exact ? [] : .caseInsensitive)
    }

    private var matches: [SubtitleLine] {
        let pattern = expression
        guard !query.isEmpty, !regex || pattern != nil else { return [] }
        return lines.filter { line in
            blocks(line.text).contains { text, isTag in
                if isTag { return false }
                if let pattern {
                    return pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
                }
                return text.range(of: query, options: options) != nil
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(ui("Bul"), text: $query)
                    TextField(ui("Değiştir"), text: $replacement)
                    Toggle(ui("Büyük/küçük harf duyarlı"), isOn: $exact)
                    Toggle(ui("Düzenli ifade"), isOn: $regex)
                    Toggle(ui("ASS etiketlerini atla"), isOn: $skipTags)
                }
                Section(selection.isEmpty ? ui("Tüm satırlar") : ui("Seçili satırlar")) {
                    let results = matches
                    if !results.isEmpty {
                        let index = min(position, results.count - 1)
                        Text("\(index + 1) / \(results.count) · \(SubtitleLine.timestamp(results[index].start))")
                            .font(.caption.monospacedDigit())
                        Text(results[index].text)
                        HStack {
                            Button(ui("Önceki")) { position = (index + results.count - 1) % results.count }
                            Spacer()
                            Button(ui("Sonraki")) { position = (index + 1) % results.count }
                        }
                        .buttonStyle(.borderless)
                        Button(ui("Bu satırda değiştir")) { replace([results[index].id]) }
                        Button(ui("Tümünü değiştir")) { replace(Set(results.map(\.id))) }
                    } else if !query.isEmpty {
                        Text(regex && expression == nil ? ui("Düzenli ifadeyi kontrol edin.") : ui("Eşleşme bulunamadı"))
                    }
                }
            }
            .navigationTitle(ui("Bul ve değiştir"))
            .onChange(of: query) { _ in position = 0 }
            .onChange(of: regex) { _ in position = 0 }
            .onChange(of: exact) { _ in position = 0 }
            .onChange(of: skipTags) { _ in position = 0 }
            .toolbar { Button(ui("Bitti")) { dismiss() } }
        }
    }

    private func replace(_ ids: Set<Int>) {
        let pattern = expression
        guard !regex || pattern != nil else { return }
        let script = model.document.editing(ids) { line in
            var updated = line
            updated.text = blocks(line.text).map { part, isTag in
                if isTag { return "{" + part + "}" }
                if let pattern {
                    return pattern.stringByReplacingMatches(in: part, range: NSRange(part.startIndex..., in: part),
                                                            withTemplate: replacement)
                }
                return part.replacingOccurrences(of: query, with: replacement, options: options)
            }.joined()
            return [updated]
        }
        model.commitEdit(script)
    }
}

struct TranslationEditor: View {
    @ObservedObject var model: PlayerViewModel
    let lines: [SubtitleLine]
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var translation = ""
    @State private var block = 0
    @State private var parts: [(String, Bool)] = []
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if model.hasVideo {
                    VideoSurface(images: model.images, player: model.player)
                        .aspectRatio(model.aspectRatio, contentMode: .fit)
                        .frame(maxHeight: 164)
                        .background(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if lines.indices.contains(index), parts.indices.contains(block) {
                            let line = lines[index]
                            Text("\(index + 1) / \(lines.count) · \(SubtitleLine.timestamp(line.start))")
                                .font(.caption.monospacedDigit())
                            Text(parts[block].0).font(.headline)
                            TextField(ui("Çeviri"), text: $translation, axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                                .focused($focused)
                                .onSubmit { advance() }
                            HStack {
                                Button(ui("Kopyala")) { translation = parts[block].0 }
                                Spacer()
                                Button(model.isPlaying ? ui("Durdur") : ui("Dinle")) {
                                    if model.isPlaying { model.pause() }
                                    else { model.playSelection(from: line.start, to: line.end) }
                                }
                                Spacer()
                                Button(ui("İleri")) { advance() }.buttonStyle(.borderedProminent)
                            }
                            Button(ui("Satırı atla")) { open(index + 1) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .padding()
            .navigationTitle(ui("Çeviri"))
            .toolbar { Button(ui("Bitti")) { dismiss() } }
            .onAppear { if parts.isEmpty { open(0) } }
            .onDisappear { model.pause() }
        }
    }

    private func open(_ start: Int) {
        if model.isPlaying { model.pause() }
        for next in start..<lines.count {
            let segments = ASSOverrides.blocks(lines[next].text)
            guard let first = segments.firstIndex(where: { !$0.1 }) else { continue }
            index = next
            parts = segments
            block = first
            translation = ""
            model.seek(to: lines[next].start)
            focused = true
            return
        }
        dismiss()
    }

    private func advance() {
        if !translation.isEmpty { parts[block].0 = translation }
        if let next = parts.indices.first(where: { $0 > block && !parts[$0].1 }) {
            block = next
            translation = ""
            return
        }
        let text = parts.map { $0.1 ? "{" + $0.0 + "}" : $0.0 }.joined()
        if text != lines[index].text { model.commitTranslation(id: lines[index].id, text: text) }
        open(index + 1)
    }
}
