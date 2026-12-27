import SwiftUI

struct TrackPicker: View {
    @ObservedObject var model: PlayerViewModel
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [EmbeddedSubtitles.Track] = []
    @State private var selected: EmbeddedSubtitles.Track?
    @State private var message = ""
    @State private var confirm = false
    @State private var pending = ""
    @State private var loading = true

    @State private var area = SubtitleOCR.Area.bottom
    @State private var language = "auto"
    @State private var step: Int64 = 250
    @State private var progress = 0.0
    @State private var scanning = false
    @State private var cues: [SubtitleOCR.Cue] = []

    private func open(_ script: String) {
        if model.hasChanges {
            pending = script
            confirm = true
        } else {
            model.importEmbedded(script)
            dismiss()
        }
    }

    private var scanControls: some View {
        Section(ui("Görüntüden oku · OCR")) {
            if scanning {
                ProgressView(value: progress) { Text(ui("Taranıyor · \(Int(progress * 100))%", "Scanning · \(Int(progress * 100))%")) }
                Button(ui("Taramayı durdur"), role: .destructive) { scanning = false }
            } else if !cues.isEmpty {
                Button(ui("\(cues.count) satırı düzenleyicide aç", "Open \(cues.count) lines in editor")) {
                    open(model.subtitleTemplate + cues.map(\.row).joined(separator: "\n") + "\n")
                }
                Button(ui("Yeniden tara")) { cues.removeAll() }
                ForEach(cues.prefix(5), id: \.start) { cue in
                    VStack(alignment: .leading) {
                        Text("\(SubtitleLine.timestamp(cue.start)) → \(SubtitleLine.timestamp(cue.end))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(cue.text)
                    }
                }
            } else {
                Picker(ui("Bölge"), selection: $area) {
                    ForEach(SubtitleOCR.Area.allCases, id: \.self) { Text(ui($0.rawValue)).tag($0) }
                }.pickerStyle(.segmented)
                Picker(ui("Dil"), selection: $language) {
                    Text(ui("Otomatik")).tag("auto")
                    Text(ui("Türkçe")).tag("tr")
                    Text(ui("İngilizce")).tag("en")
                    Text(ui("Japonca")).tag("ja")
                }
                Picker(ui("Tarama aralığı"), selection: $step) {
                    ForEach([Int64(100), 250, 500], id: \.self) { Text("\($0) ms").tag($0) }
                }
                Button { message = ""; progress = 0; scanning = true } label: {
                    Label(ui("Videoyu tara"), systemImage: "text.viewfinder")
                }.disabled(loading)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView(ui("Altyazı okunuyor")) }
                if !message.isEmpty { Text(message) }
                ForEach(choices) { choice in
                    Button { selected = choice } label: {
                        Label(choice.title, systemImage: "captions.bubble").frame(minHeight: 44)
                    }.disabled(loading || scanning)
                }
                scanControls
            }
            .navigationTitle(ui("Altyazıyı çıkar"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(ui("Kapat")) { dismiss() } }
            .task(id: scanning) {
                guard scanning else { return }
                do {
                    let result = try await SubtitleOCR.scan(url, area: area, step: step, language: language) { progress = $0 }
                    try Task.checkCancellation()
                    cues = result
                    if result.isEmpty { message = ui("Yazı bulunamadı. Başka bir bölge deneyin.") }
                } catch {
                    if Task.isCancelled { return }
                    message = ui("Video taranamadı.")
                }
                scanning = false
            }
            .task(id: selected?.id) {
                loading = true
                defer { loading = false }
                do {
                    if let selected {
                        let script = try await EmbeddedSubtitles.extract(url, id: selected.id, template: model.subtitleTemplate)
                        try Task.checkCancellation()
                        open(script)
                    } else {
                        choices = try await EmbeddedSubtitles.tracks(url)
                        message = choices.isEmpty ? ui("Ayrı altyazı parçası bulunamadı.") : ""
                    }
                } catch {
                    if !Task.isCancelled { message = ui("Altyazı parçası okunamadı.") }
                }
            }
            .confirmationDialog(ui("Kaydedilmemiş değişiklikler silinsin mi?"), isPresented: $confirm, titleVisibility: .visible) {
                Button(ui("Değişiklikleri bırak ve aç"), role: .destructive) {
                    model.importEmbedded(pending)
                    dismiss()
                }
                Button(ui("İptal"), role: .cancel) { selected = nil }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
