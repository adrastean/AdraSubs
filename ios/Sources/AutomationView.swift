import SwiftUI

struct AutomationView: View {
    @ObservedObject var model: PlayerViewModel
    let selection: Set<Int>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var karaoke = true
    @State private var preset = 2
    @AppStorage("karaokePattern") private var pattern = KaraokeTemplate.presets[2]
    @AppStorage("luaSource") private var source = """
    aegisub.register_macro("Trim", "", function(subs, sel)
      for _, i in ipairs(sel) do
        local line = subs[i]
        line.text = line.text:gsub("^%s+", ""):gsub("%s+$", "")
        subs[i] = line
      end
    end)
    """
    @State private var running = false
    @State private var error = ""
    @State private var changes: [Int: SubtitleLine] = [:]
    @State private var saveName = ""
    @State private var saving = false
    @State private var library = UserDefaults.standard.dictionary(forKey: "automationLibrary") as? [String: String] ?? [:]

    private var prefix: String { karaoke ? "K:" : "L:" }
    private var code: String { karaoke ? (preset < 0 ? pattern : KaraokeTemplate.presets[preset]) : source }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(ui("Araç"), selection: $karaoke) {
                        Text("Karaoke").tag(true)
                        Text("Lua").tag(false)
                    }.pickerStyle(.segmented)
                    if karaoke {
                        Picker(ui("Efekt"), selection: $preset) {
                            ForEach(KaraokeTemplate.presets.indices, id: \.self) { i in
                                Text(effectName(i)).tag(i)
                            }
                            Text(ui("Özel", "Custom")).tag(-1)
                        }
                    }
                    if !karaoke || preset < 0 {
                        TextEditor(text: karaoke ? $pattern : $source)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .frame(minHeight: karaoke ? 80 : 160)
                        Text(karaoke ? "$start · $mid · $end · $dur · $kdur · $i" : "subs · sel · active · aegisub.register_macro")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Menu(ui("Kitaplığım")) {
                            Button(ui("Kaydet")) { saving = true }
                            ForEach(library.keys.filter { $0.hasPrefix(prefix) }.sorted(), id: \.self) { key in
                                Button(String(key.dropFirst(2))) {
                                    if karaoke { pattern = library[key] ?? ""; preset = -1 }
                                    else { source = library[key] ?? "" }
                                }
                            }
                        }
                        Spacer()
                        if running { ProgressView() }
                        else {
                            Button(ui("Önizle", "Preview")) { preview() }
                                .buttonStyle(.borderedProminent).disabled(code.isEmpty)
                        }
                    }
                } header: {
                    Text(selection.isEmpty ? ui("Tüm satırlar") : ui("Seçili satırlar"))
                }
                .disabled(running)
                if !error.isEmpty { Text(error).font(.footnote).textSelection(.enabled) }
                if !changes.isEmpty {
                    Section(ui("\(changes.count) satır değişecek", "\(changes.count) lines will change")) {
                        ForEach(changes.keys.sorted(), id: \.self) { id in
                            if let line = changes[id] {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(SubtitleLine.timestamp(line.start)) → \(SubtitleLine.timestamp(line.end)) · \(line.style)")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Text(line.text).lineLimit(4)
                                }
                            }
                        }
                    }
                }
            }
            .animation(reduced ? nil : .easeInOut(duration: 0.18), value: karaoke)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(ui("Otomasyon", "Automation"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("İptal")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Uygula")) {
                        model.commitEdit(model.document.editing(Set(changes.keys)) { [changes[$0.id] ?? $0] })
                        dismiss()
                    }.disabled(running || changes.isEmpty)
                }
            }
            .alert(ui("Kitaplığıma kaydet"), isPresented: $saving) {
                TextField(ui("Ad", "Name"), text: $saveName)
                Button(ui("İptal"), role: .cancel) {}
                Button(ui("Kaydet")) {
                    library[prefix + saveName] = code
                    UserDefaults.standard.set(library, forKey: "automationLibrary")
                    saveName = ""
                }.disabled(saveName.trimmingCharacters(in: .whitespaces).isEmpty || code.utf8.count > 131072)
            }
            .onChange(of: code) { _ in changes = [:]; error = "" }
            .onChange(of: karaoke) { _ in changes = [:]; error = "" }
        }
    }

    private func preview() {
        let document = model.document
        let ids = selection
        let isTemplate = karaoke
        let input = code
        running = true
        error = ""
        changes = [:]
        Task {
            defer { running = false }
            do {
                let result = try await Self.generate(document, ids: ids, template: isTemplate, code: input)
                changes = result
                if result.isEmpty { error = ui("Değişiklik yok", "No changes") }
            } catch { self.error = error.localizedDescription }
        }
    }

    private nonisolated static func generate(_ document: SubtitleDocument, ids: Set<Int>,
                                              template: Bool, code: String) async throws -> [Int: SubtitleLine] {
        let lines = document.lines
        let indices = lines.indices.filter { ids.isEmpty || ids.contains(lines[$0].id) }
        var output: [Int: SubtitleLine] = [:]
        var bytes = 0
        func failure(_ message: String) -> NSError {
            NSError(domain: "Automation", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        if template {
            for i in indices where !lines[i].text.isEmpty {
                var line = lines[i]
                guard let value = KaraokeTemplate.render(code, track: KaraokeTrack(line)) else {
                    throw failure(ui("Şablonu ve değişkenleri kontrol edin.", "Check the template and variables."))
                }
                bytes += value.utf8.count
                guard bytes <= 16 * 1024 * 1024 else {
                    throw failure(ui("Daha az satır seçin.", "Select fewer lines."))
                }
                line.text = value
                if line != lines[i] { output[line.id] = line }
            }
        } else {
            let rows = lines.map { line in
                MacroLine(text: line.text, style: line.style, actor: document.field("name", in: line) ?? "",
                          effect: document.field("effect", in: line) ?? "", layer: Int32(clamping: line.layer),
                          startTime: line.start, endTime: line.end)
            }
            let result = runMacro(source: code, lines: rows, selected: indices.map { UInt32($0 + 1) })
            guard result.error.isEmpty, result.lines.count == lines.count else { throw failure(result.error) }
            for i in indices {
                let row = result.lines[i]
                var line = lines[i]
                line.text = row.text
                line.style = row.style
                line.layer = Int(row.layer)
                line.start = row.startTime / 10 * 10
                line.end = row.endTime / 10 * 10
                document.updateField("name", value: row.actor, line: &line)
                document.updateField("effect", value: row.effect, line: &line)
                if line != lines[i] { output[line.id] = line }
            }
        }
        return output
    }
}

func effectName(_ index: Int) -> String {
    [ui("Dolgu"), ui("Kenar"), ui("Nabız", "Pulse"), ui("Bulanıklık", "Blur"), ui("Parıltı", "Glow")][index]
}
