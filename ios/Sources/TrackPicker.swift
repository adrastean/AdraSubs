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
        Section("Görüntüden oku · OCR") {
            if scanning {
                ProgressView(value: progress) { Text("Taranıyor · \(Int(progress * 100))%") }
                Button("Taramayı durdur", role: .destructive) { scanning = false }
            } else if !cues.isEmpty {
                Button("\(cues.count) satırı düzenleyicide aç") {
                    open(model.subtitleTemplate + cues.map(\.row).joined(separator: "\n") + "\n")
                }
                Button("Yeniden tara") { cues.removeAll() }
                ForEach(cues.prefix(5), id: \.start) { cue in
                    VStack(alignment: .leading) {
                        Text("\(SubtitleLine.timestamp(cue.start)) → \(SubtitleLine.timestamp(cue.end))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(cue.text)
                    }
                }
            } else {
                Picker("Bölge", selection: $area) {
                    ForEach(SubtitleOCR.Area.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Dil", selection: $language) {
                    Text("Otomatik").tag("auto")
                    Text("Türkçe").tag("tr")
                    Text("İngilizce").tag("en")
                    Text("Japonca").tag("ja")
                }
                Picker("Tarama aralığı", selection: $step) {
                    ForEach([Int64(100), 250, 500], id: \.self) { Text("\($0) ms").tag($0) }
                }
                Button { message = ""; progress = 0; scanning = true } label: {
                    Label("Videoyu tara", systemImage: "text.viewfinder")
                }.disabled(loading)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Altyazı okunuyor") }
                if !message.isEmpty { Text(message) }
                ForEach(choices) { choice in
                    Button { selected = choice } label: {
                        Label(choice.title, systemImage: "captions.bubble").frame(minHeight: 44)
                    }.disabled(loading || scanning)
                }
                scanControls
            }
            .navigationTitle("Altyazıyı çıkar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { dismiss() } }
            .task(id: scanning) {
                guard scanning else { return }
                do {
                    let result = try await SubtitleOCR.scan(url, area: area, step: step, language: language) { progress = $0 }
                    try Task.checkCancellation()
                    cues = result
                    if result.isEmpty { message = "Yazı bulunamadı. Başka bir bölge deneyin." }
                } catch {
                    if Task.isCancelled { return }
                    message = "Video taranamadı."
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
                        message = choices.isEmpty ? "Ayrı altyazı parçası bulunamadı." : ""
                    }
                } catch {
                    if !Task.isCancelled { message = "Altyazı parçası okunamadı." }
                }
            }
            .confirmationDialog("Kaydedilmemiş değişiklikler silinsin mi?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Değişiklikleri bırak ve aç", role: .destructive) {
                    model.importEmbedded(pending)
                    dismiss()
                }
                Button("İptal", role: .cancel) { selected = nil }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
