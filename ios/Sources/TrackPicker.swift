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

    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Altyazı okunuyor") }
                if !message.isEmpty { Text(message) }
                ForEach(choices) { choice in
                    Button { selected = choice } label: {
                        Label(choice.title, systemImage: "captions.bubble").frame(minHeight: 44)
                    }.disabled(loading)
                }
            }
            .navigationTitle("Altyazıyı çıkar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { dismiss() } }
            .task(id: selected?.id) {
                loading = true
                defer { loading = false }
                do {
                    if let selected {
                        let script = try await EmbeddedSubtitles.extract(url, id: selected.id, template: model.subtitleTemplate)
                        try Task.checkCancellation()
                        if model.hasChanges {
                            pending = script
                            confirm = true
                        } else {
                            model.importEmbedded(script)
                            dismiss()
                        }
                    } else {
                        choices = try await EmbeddedSubtitles.tracks(url)
                        message = choices.isEmpty ? "Desteklenen metin parçası bulunamadı. Görüntüye işlenmiş yazılar ayrılamaz." : ""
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
