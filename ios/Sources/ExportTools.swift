import SwiftUI
import UniformTypeIdentifiers

struct FilteredExport: View {
    let document: SubtitleDocument
    let time: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var options = SubtitleDocument.ExportOptions()
    @State private var visible = false
    @State private var srt = false
    @State private var convert = false
    @State private var input = 24000.0 / 1001
    @State private var output = 25.0
    @State private var file: ASSFile?
    @State private var saving = false
    @State private var error = ""
    private let rates = [15.0, 24000.0 / 1001, 24, 25, 30000.0 / 1001, 30, 48, 50, 60000.0 / 1001, 60]

    var body: some View {
        NavigationStack {
            Form {
                Picker(ui("Biçim", "Format"), selection: $srt) {
                    Text("ASS").tag(false)
                    Text("SRT").tag(true)
                }.pickerStyle(.segmented)
                Section {
                    Toggle(ui("Yalnız bu karedeki satırlar", "Only lines on this frame"), isOn: $visible)
                    if visible { Text(SubtitleLine.timestamp(time)).monospacedDigit() }
                    if !srt {
                        Toggle(ui("Yorumları çıkar", "Remove comments"), isOn: $options.omitComments)
                        Toggle(ui("Proje yollarını temizle", "Remove project paths"), isOn: $options.cleanProject)
                        Toggle(ui("Eksik stilleri düzelt", "Fix missing styles"), isOn: $options.fixStyles)
                    }
                }
                Section {
                    Toggle(ui("Kare hızını dönüştür", "Convert frame rate"), isOn: $convert)
                    if convert {
                        rate(ui("Kaynak", "Source"), $input)
                        rate(ui("Hedef", "Target"), $output)
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(ui("Filtreli dışa aktar", "Export with filters"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("Kapat")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Dışa aktar", "Export")) {
                        var settings = options
                        settings.visibleAt = visible ? time : nil
                        settings.scale = convert ? input / output : 1
                        if document.lines.contains(where: { Double($0.end) * settings.scale >= 3_599_999_995 }) {
                            error = ui("Dönüşüm ASS zaman sınırını aşıyor.", "Conversion exceeds the ASS time limit.")
                            return
                        }
                        let script = document.exported(settings)
                        let filtered = SubtitleDocument(script)
                        guard !filtered.lines.isEmpty, filtered.lines.allSatisfy({ $0.end < 3_600_000_000 }) else {
                            error = ui("Geçerli satır bulunamadı.", "No valid lines to export.")
                            return
                        }
                        file = ASSFile(script: srt ? SubRip.export(filtered) : script)
                        saving = true
                    }
                }
            }
            .fileExporter(isPresented: $saving, document: file, contentType: srt ? ASSFile.srt : ASSFile.type,
                          defaultFilename: srt ? "AdraSubs-export.srt" : "AdraSubs-export.ass") { result in
                switch result {
                case .success: dismiss()
                case .failure(let failure): error = failure.localizedDescription
                }
            }
        }
    }

    private func rate(_ title: String, _ value: Binding<Double>) -> some View {
        Picker(title, selection: value) {
            ForEach(rates, id: \.self) { fps in
                Text(fps.formatted(.number.precision(.fractionLength(0...3))) + " fps").tag(fps)
            }
        }
    }
}

struct ProjectFonts: View {
    @Environment(\.dismiss) private var dismiss
    let names: [String]
    let files: [URL]
    @State private var sharing = false

    @MainActor init(document: SubtitleDocument) {
        let used = document.usedFonts
        names = used
        files = Array(Set(used.flatMap { Array(FontLibrary.files[$0.lowercased()] ?? []) }))
    }

    var body: some View {
        NavigationStack {
            List {
                if !files.isEmpty {
                    Button { sharing = true } label: {
                        Label(ui("Font dosyalarını paylaş", "Share font files") + " (\(files.count))",
                              systemImage: "square.and.arrow.up")
                    }
                }
                ForEach(names, id: \.self) { name in
                    let local = FontLibrary.files[name.lowercased()] != nil
                    let available = local || !UIFont.fontNames(forFamilyName: name).isEmpty || UIFont(name: name, size: 16) != nil
                    VStack(alignment: .leading) {
                        Text(name)
                        Text(local ? ui("Uygulamada", "In app") : available ? ui("Sistem") : ui("Eksik", "Missing"))
                            .font(.caption).foregroundStyle(available ? Color.secondary : Color.orange)
                    }
                }
                if names.isEmpty { Text(ui("Kullanılan font bulunamadı.", "No fonts in use.")) }
            }
            .navigationTitle(ui("Proje fontları", "Project fonts"))
            .toolbar { Button(ui("Kapat")) { dismiss() } }
            .sheet(isPresented: $sharing) { FontShare(files: files) }
        }
    }
}

private struct FontShare: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
