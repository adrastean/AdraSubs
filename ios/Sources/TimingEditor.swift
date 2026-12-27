import AVFoundation
import SwiftUI

struct TimingEditor: View {
    @ObservedObject var model: PlayerViewModel
    let selection: Set<Int>
    @Environment(\.dismiss) private var dismiss
    @State private var processor = TimingProcessor()
    @State private var styles: Set<String>
    @State private var useSelection: Bool
    @State private var readFrames = false
    @State private var frameError = false

    init(model: PlayerViewModel, selection: Set<Int>) {
        self.model = model
        self.selection = selection
        _styles = State(initialValue: Set(model.document.lines.map(\.style)))
        _useSelection = State(initialValue: !selection.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kapsam") {
                    if !selection.isEmpty {
                        Toggle("Yalnız seçili satırlar", isOn: $useSelection)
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
                Section("Giriş ve çıkış payı") {
                    milliseconds("Başlangıcı erkene al", $processor.leadIn)
                    milliseconds("Bitişi uzat", $processor.leadOut)
                }
                Section("Komşu satırlar") {
                    milliseconds("Boşluk sınırı", $processor.gap)
                    milliseconds("Çakışma sınırı", $processor.overlap)
                    Text("İlk satırın payı %\(processor.bias)")
                    Slider(value: Binding(get: { Double(processor.bias) },
                                          set: { processor.bias = Int64($0) }), in: 0...100, step: 5)
                }
                if let url = model.videoURL {
                    Section("Anahtar karelere hizala") {
                        Toggle("Videoyu tara", isOn: $readFrames)
                        if readFrames {
                            if frameError { Text("Anahtar kareler okunamadı.") }
                            else if processor.keyframes.isEmpty { ProgressView() }
                            else {
                                Text("\(processor.keyframes.count) anahtar kare")
                                milliseconds("Başlangıç · önce", $processor.startBefore)
                                milliseconds("Başlangıç · sonra", $processor.startAfter)
                                milliseconds("Bitiş · önce", $processor.endBefore)
                                milliseconds("Bitiş · sonra", $processor.endAfter)
                            }
                        }
                    }
                    .task(id: readFrames) {
                        processor.keyframes = []
                        frameError = false
                        guard readFrames else { return }
                        do {
                            let frames = try await Self.keyframes(url)
                            guard !Task.isCancelled else { return }
                            processor.keyframes = frames
                            frameError = frames.isEmpty
                        } catch {
                            if !Task.isCancelled { frameError = true }
                        }
                    }
                }
            }
            .navigationTitle("Zamanlama düzelt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uygula") {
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

    private nonisolated static func keyframes(_ url: URL) async throws -> [Int64] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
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
        var frames: [Int64] = []
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [NSDictionary]
            if attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool == true { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if time.isFinite && time >= 0 && time < 3_600_000 {
                frames.append(Int64((time * 1000).rounded()))
            }
        }
        if let error = reader.error { throw error }
        return frames.sorted()
    }
}
