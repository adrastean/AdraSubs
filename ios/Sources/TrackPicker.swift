import SwiftUI

struct TrackPicker: View {
    @ObservedObject var model: PlayerViewModel
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [EmbeddedSubtitles.Track] = []
    @State private var selected: EmbeddedSubtitles.Track?
    @State private var request = UUID()
    @State private var message = ""
    @State private var confirm = false
    @State private var pending = ""
    @State private var loading = true

    @State private var area = SubtitleOCR.Area.bottom
    @State private var language = "auto"
    @State private var step: Int64 = 250
    @State private var progress = 0.0
    @State private var scanning = false
    @State private var pgs: EmbeddedSubtitles.Track?
    @State private var choosingPGS: EmbeddedSubtitles.Track?
    @AppStorage("pgsLanguage") private var pgsLanguage = "auto"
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
                let review = cues.indices.filter { !cues[$0].originals.isEmpty }
                if !review.isEmpty {
                    NavigationLink {
                        PGSReview(cues: $cues, indices: review)
                    } label: {
                        Label(ui("Görüntüden düzelt", "Review images") + " (\(review.count))", systemImage: "pencil")
                    }
                }
                Button(ui("\(cues.count) satırı düzenleyicide aç", "Open \(cues.count) lines in editor")) {
                    open(model.subtitleTemplate + cues.map(\.row).joined(separator: "\n") + "\n")
                }
                Button(ui("Yeniden tara")) { cues.removeAll(); pgs = nil }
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
                    Button {
                        if choice.pgs {
                            choosingPGS = choice
                        } else {
                            selected = choice
                            request = UUID()
                        }
                    } label: {
                        Label(choice.title + (choice.pgs ? " · OCR" : ""), systemImage: "captions.bubble")
                            .frame(minHeight: 44)
                    }.disabled(loading || scanning || !cues.isEmpty || (choice.bitmap && !choice.pgs))
                }
                scanControls
            }
            .navigationTitle(ui("Altyazıyı çıkar"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(ui("Kapat")) { dismiss() } }
            .sheet(item: $choosingPGS) { track in
                NavigationStack {
                    Form {
                        Text(track.title)
                        Picker(ui("OCR dili", "OCR language"), selection: $pgsLanguage) {
                            Text(ui("Otomatik")).tag("auto")
                            ForEach(SubtitleOCR.languages(), id: \.self) { code in
                                Text(Locale(identifier: ui("tr", "en")).localizedString(forIdentifier: code) ?? code).tag(code)
                            }
                        }
                        Button(ui("Taramayı başlat", "Start scan")) {
                            choosingPGS = nil
                            pgs = track
                            message = ""
                            progress = 0
                            scanning = true
                        }
                    }
                    .navigationTitle("PGS · OCR")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button(ui("İptal")) { choosingPGS = nil } }
                }.presentationDetents([.medium, .large])
            }
            .task(id: scanning) {
                guard scanning else { return }
                do {
                    let result: [SubtitleOCR.Cue]
                    if let pgs, let source = model.mkvSource {
                        result = try await SubtitleOCR.scanPGS(source, stream: pgs.id, language: pgsLanguage) { progress = $0 }
                    } else if let source = model.mkvSource {
                        result = try await MKVStream.scan(source, area: area, step: step, language: language) { progress = $0 }
                    } else {
                        result = try await SubtitleOCR.scan(url, area: area, step: step, language: language) { progress = $0 }
                    }
                    try Task.checkCancellation()
                    cues = result
                    if result.isEmpty { message = ui("Yazı bulunamadı.", "No text found.") }
                } catch {
                    if Task.isCancelled { return }
                    message = pgs == nil ? ui("Video taranamadı.") : ui("Altyazı parçası okunamadı.")
                }
                scanning = false
                pgs = nil
            }
            .task(id: request) {
                loading = true
                defer { loading = false }
                do {
                    if let selected {
                        let script: String
                        if let source = model.mkvSource, selected.codec != nil {
                            script = try await MKVSubtitles.extract(source, track: selected, template: model.subtitleTemplate)
                        } else {
                            script = try await EmbeddedSubtitles.extract(url, id: selected.id, template: model.subtitleTemplate)
                        }
                        try Task.checkCancellation()
                        open(script)
                    } else {
                        if let source = model.mkvSource {
                            choices = try await MKVSubtitles.tracks(source)
                            message = choices.contains(where: { $0.bitmap && !$0.pgs })
                                ? ui("Görüntü tabanlı parçalar metin olarak çıkarılamıyor.", "Bitmap tracks cannot be extracted as text.")
                                : ""
                            if choices.isEmpty { message = ui("Ayrı altyazı parçası bulunamadı.") }
                            return
                        }
                        choices = try await EmbeddedSubtitles.tracks(url)
                        message = choices.isEmpty ? ui("Ayrı altyazı parçası bulunamadı.") : ""
                    }
                } catch {
                    if !Task.isCancelled {
                        let reason = (error as? CocoaError)?.code == .fileReadUnsupportedScheme
                            ? ui("Desteklenmeyen altyazı biçimi.", "Unsupported subtitle format.")
                            : ui("Altyazı parçası okunamadı.")
                        message = [selected?.title, reason].compactMap { $0 }.joined(separator: "\n")
                    }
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

private struct PGSReview: View {
    @Binding var cues: [SubtitleOCR.Cue]
    let indices: [Int]

    var body: some View {
        List(indices, id: \.self) { index in
            VStack(alignment: .leading, spacing: 10) {
                Text("\(SubtitleLine.timestamp(cues[index].start)) → \(SubtitleLine.timestamp(cues[index].end))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                ForEach(cues[index].originals.indices, id: \.self) { part in
                    if let image = UIImage(data: cues[index].originals[part]) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(Color(white: 0.26), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                TextField(ui("Metin"), text: $cues[index].text, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
            }.padding(.vertical, 6)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(ui("Görüntüden düzelt", "Review images"))
    }
}
