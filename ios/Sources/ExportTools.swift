import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

struct FilteredExport: View {
    let document: SubtitleDocument
    let time: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var options = SubtitleDocument.ExportOptions()
    @State private var visible = false
    @State private var format = "ass"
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
                Picker(ui("Biçim", "Format"), selection: $format) {
                    Text("ASS").tag("ass")
                    Text("SRT").tag("srt")
                    Text("TXT").tag("txt")
                }.pickerStyle(.segmented)
                Section {
                    Toggle(ui("Yalnız bu karedeki satırlar", "Only lines on this frame"), isOn: $visible)
                    if visible { Text(SubtitleLine.timestamp(time)).monospacedDigit() }
                    if format == "ass" {
                        Toggle(ui("Yorumları çıkar", "Remove comments"), isOn: $options.omitComments)
                        Toggle(ui("Proje yollarını temizle", "Remove project paths"), isOn: $options.cleanProject)
                        Toggle(ui("Eksik stilleri düzelt", "Fix missing styles"), isOn: $options.fixStyles)
                    }
                }
                if format != "txt" {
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
                        settings.scale = convert && format != "txt" ? input / output : 1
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
                        switch format {
                        case "txt": file = ASSFile(script: filtered.plainText)
                        case "srt": file = ASSFile(script: SubRip.export(filtered))
                        default: file = ASSFile(script: script)
                        }
                        saving = true
                    }
                }
            }
            .fileExporter(isPresented: $saving, document: file,
                          contentType: format == "txt" ? .plainText : format == "srt" ? ASSFile.srt : ASSFile.type,
                          defaultFilename: "AdraSubs-export." + format) { result in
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
            .sheet(isPresented: $sharing) { ExportShare(items: files) }
        }
    }
}

private struct ExportShare: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct FramePreview: View {
    let url: URL
    let time: Int64
    let overlay: CGImage?
    let mkvImage: CGImage?
    @Environment(\.dismiss) private var dismiss
    @State private var frame: UIImage?
    private struct Snapshot: Identifiable {
        let id = UUID()
        let image: UIImage
    }
    @State private var result: Snapshot?
    @State private var subtitles = true
    @State private var failed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let frame {
                    ZStack {
                        Image(uiImage: frame).resizable()
                        if subtitles, let overlay {
                            Image(decorative: overlay, scale: 1).resizable()
                        }
                    }.aspectRatio(frame.size.width / frame.size.height, contentMode: .fit)
                    Toggle(ui("Altyazıları göster", "Show subtitles"), isOn: $subtitles).disabled(overlay == nil)
                    Button(ui("Paylaş", "Share")) {
                        var output = frame
                        if subtitles, let overlay {
                            let format = UIGraphicsImageRendererFormat()
                            format.scale = 1
                            output = UIGraphicsImageRenderer(size: frame.size, format: format).image { _ in
                                frame.draw(at: .zero)
                                UIImage(cgImage: overlay).draw(in: CGRect(origin: .zero, size: frame.size))
                            }
                        }
                        result = Snapshot(image: output)
                    }.buttonStyle(.borderedProminent)
                } else if failed {
                    Text(ui("Kare alınamadı.", "Could not capture frame."))
                } else { ProgressView() }
            }
            .padding()
            .navigationTitle(SubtitleLine.timestamp(time))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(ui("Kapat")) { dismiss() } }
            .sheet(item: $result) { snapshot in ExportShare(items: [snapshot.image]) }
            .task {
                if let mkvImage {
                    frame = UIImage(cgImage: mkvImage)
                    return
                }
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                do {
                    let image = try await generator.image(at: CMTime(value: time, timescale: 1000))
                    frame = UIImage(cgImage: image.image)
                } catch { failed = true }
            }
        }
    }
}
