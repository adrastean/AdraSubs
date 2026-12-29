import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct TimingEditor: View {
    @ObservedObject var model: PlayerViewModel
    let selection: Set<Int>
    @Environment(\.dismiss) private var dismiss
    @State private var processor = TimingProcessor()
    @State private var styles: Set<String>
    @State private var useSelection: Bool
    @State private var readFrames = false
    @State private var frameError = false
    @State private var frameTimes: [Int64] = []
    @State private var indices: [Int] = []
    @State private var importing = false
    @State private var exporting = false
    @State private var frameFile: ASSFile?
    @State private var fileError = ""

    init(model: PlayerViewModel, selection: Set<Int>) {
        self.model = model
        self.selection = selection
        _styles = State(initialValue: Set(model.document.lines.map(\.style)))
        _useSelection = State(initialValue: !selection.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(ui("Kapsam")) {
                    if !selection.isEmpty {
                        Toggle(ui("Yalnız seçili satırlar"), isOn: $useSelection)
                    }
                    ForEach(Set(model.document.lines.map(\.style)).sorted(), id: \.self) { name in
                        Toggle(name, isOn: Binding(
                            get: { styles.contains(name) },
                            set: { enabled in
                                if enabled { styles.insert(name) } else { styles.remove(name) }
                            }
                        ))
                    }
                }
                Section(ui("Giriş ve çıkış payı")) {
                    milliseconds(ui("Başlangıcı erkene al"), $processor.leadIn)
                    milliseconds(ui("Bitişi uzat"), $processor.leadOut)
                }
                Section(ui("Komşu satırlar")) {
                    milliseconds(ui("Boşluk sınırı"), $processor.gap)
                    milliseconds(ui("Çakışma sınırı"), $processor.overlap)
                    Text(ui("İlk satırın payı %\(processor.bias)", "First line share \(processor.bias)%"))
                    Slider(value: Binding(get: { Double(processor.bias) },
                                          set: { processor.bias = Int64($0) }), in: 0...100, step: 5)
                }
                if let url = model.videoURL {
                    Section(ui("Anahtar karelere hizala")) {
                        Toggle(ui("Videoyu tara"), isOn: $readFrames)
                        if readFrames {
                            if frameError { Text(ui("Anahtar kareler okunamadı.")) }
                            else if processor.keyframes.isEmpty { ProgressView() }
                            else {
                                Text(ui("\(processor.keyframes.count) anahtar kare", "\(processor.keyframes.count) keyframes"))
                                Button(ui("Anahtar kareleri yükle", "Load keyframes")) { importing = true }
                                Button(ui("Anahtar kareleri kaydet", "Save keyframes")) {
                                    let rows = indices.map { String($0) }.joined(separator: "\n")
                                    frameFile = ASSFile(script: "# keyframe format v1\nfps 0\n" + rows + "\n")
                                    exporting = true
                                }
                                if !fileError.isEmpty { Text(fileError).foregroundStyle(.red) }
                                milliseconds(ui("Başlangıç · önce"), $processor.startBefore)
                                milliseconds(ui("Başlangıç · sonra"), $processor.startAfter)
                                milliseconds(ui("Bitiş · önce"), $processor.endBefore)
                                milliseconds(ui("Bitiş · sonra"), $processor.endAfter)
                            }
                        }
                    }
                    .task(id: readFrames) {
                        processor.keyframes = []
                        frameTimes = []
                        indices = []
                        fileError = ""
                        frameError = false
                        guard readFrames else { return }
                        do {
                            let frames = try await Self.keyframes(url)
                            guard !Task.isCancelled else { return }
                            frameTimes = frames.times
                            indices = frames.keys
                            processor.keyframes = indices.map { frameTimes[$0] }
                            frameError = indices.isEmpty
                        } catch {
                            if !Task.isCancelled { frameError = true }
                        }
                    }
                }
            }
            .navigationTitle(ui("Zamanlama düzelt"))
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .data]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    indices = try TimingProcessor.frameNumbers(text, count: frameTimes.count)
                    processor.keyframes = indices.map { frameTimes[$0] }
                    fileError = ""
                } catch { fileError = ui("Anahtar kare dosyasını kontrol edin.", "Check the keyframe file.") }
            }
            .fileExporter(isPresented: $exporting, document: frameFile, contentType: .plainText,
                          defaultFilename: "keyframes.txt") { result in
                if case .failure(let error) = result { fileError = error.localizedDescription }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ui("İptal")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Uygula")) {
                        let script = processor.process(model.document, selection: useSelection ? selection : [], styles: styles)
                        model.commitEdit(script)
                        dismiss()
                    }
                    .disabled(styles.isEmpty || (readFrames && processor.keyframes.isEmpty))
                }
            }
        }
    }

    private func milliseconds(_ title: String, _ value: Binding<Int64>) -> some View {
        Stepper("\(title) · \(value.wrappedValue) ms", value: value, in: 0...5000, step: 10)
    }

    private nonisolated static func keyframes(_ url: URL) async throws -> (times: [Int64], keys: [Int]) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "mkv" { return try await MKVStream.keyframes(url) }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
        guard reader.startReading() else { throw CocoaError(.fileReadCorruptFile) }
        var frames: [(time: Int64, key: Bool)] = []
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [NSDictionary]
            let key = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if time.isFinite && time >= 0 && time < 3_600_000 {
                frames.append((Int64((time * 1000).rounded()), key))
            }
        }
        if let error = reader.error { throw error }
        frames.sort { $0.time < $1.time }
        return (frames.map { $0.time }, frames.indices.filter { frames[$0].key })
    }
}
