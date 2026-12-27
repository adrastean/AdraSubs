import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

private struct ASSFile: FileDocument {
    static let type = UTType(filenameExtension: "ass", conformingTo: .data) ?? .data
    static let srt = UTType(filenameExtension: "srt", conformingTo: .data) ?? .data
    static var readableContentTypes: [UTType] { [type, srt] }
    let script: String

    init(script: String) { self.script = script }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
              let text = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        script = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(script.utf8))
    }
}

@MainActor
struct ContentView: View {
    @StateObject private var model = PlayerViewModel()
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @State private var choosingVideo = false
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var exportFile: ASSFile?
    @State private var exportingSRT = false
    @State private var confirmDiscard = false
    @State private var creatingNew = false
    @State private var showStyles = false
    @State private var visual = false
    @State private var tool: VisualTool = .position
    @State private var beforeVisual = ""

    var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > 550
            VStack(spacing: 8) {
                if visual, let draft = Binding($model.draft) {
                    HStack {
                        Button("İptal") { draft.wrappedValue.text = beforeVisual; visual = false }
                        Spacer()
                        Menu {
                            Picker("Araç", selection: $tool) {
                                ForEach(VisualTool.allCases) { Text($0.rawValue).tag($0) }
                            }
                            if tool.keys.contains("clip") {
                                Button("Maskeyi ters çevir") {
                                    let text = draft.wrappedValue.text
                                    let inverse = ASSOverrides.value("iclip", in: text)
                                    if let value = inverse ?? ASSOverrides.value("clip", in: text) {
                                        let name = inverse == nil ? "iclip" : "clip"
                                        draft.wrappedValue.text = ASSOverrides.setting("\\\(name)(\(value))", replacing: tool.keys, in: text)
                                    }
                                }
                            }
                            Button("Etiketi kaldır") {
                                draft.wrappedValue.text = ASSOverrides.setting("", replacing: tool.keys, in: draft.wrappedValue.text)
                            }
                        } label: {
                            Label(tool.rawValue, systemImage: "chevron.down")
                        }
                        Spacer()
                        Button("Bitti") { visual = false }.bold()
                    }
                    preview
                    Slider(value: Binding(
                        get: { Double(model.currentTimeMs) },
                        set: { model.seek(to: Int64($0.rounded())) }
                    ), in: Double(draft.wrappedValue.start)...Double(max(draft.wrappedValue.start + 1, draft.wrappedValue.end)))
                    Text(timecode(model.currentTimeMs)).monospacedDigit()
                } else {
                    HStack {
                        Text("SubForge")
                            .font(.title2.bold())
                        Spacer()
                        if let line = model.draft {
                            Button {
                                beforeVisual = line.text
                                visual = true
                            } label: {
                                Label("Görsel", systemImage: "move.3d").frame(minHeight: 44)
                            }
                            .disabled(!line.isValid)
                        } else {
                            Button { showStyles = true } label: {
                                Image(systemName: "paintbrush").frame(width: 44, height: 44)
                            }
                            .disabled(model.draft != nil)
                            .accessibilityLabel("Stil yöneticisi")
                            Menu {
                                Button("Yeni .ass") { replaceDocument(new: true) }
                                Button("Kaydet") {
                                    if model.subtitleURL == nil { export() } else { model.save() }
                                }
                                Button("Farklı Kaydet") { export() }
                                Button("SRT dışa aktar") { export(srt: true) }
                                    .disabled(model.document.lines.isEmpty)
                            } label: {
                                Label("Dosya", systemImage: model.hasChanges ? "doc.badge.ellipsis" : "doc")
                                    .font(.subheadline)
                                    .frame(minHeight: 44)
                            }
                            .disabled(model.draft != nil)
                        }
                        Text("Rust \(engineVersion())")
                            .font(.caption.monospaced())
                            .foregroundStyle(.mint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.mint.opacity(0.12), in: Capsule())
                            .accessibilityHint(Text(engineGreeting()))
                    }

                    let layout = landscape
                        ? AnyLayout(HStackLayout(spacing: 20))
                        : AnyLayout(VStackLayout(spacing: 20))
                    layout {
                        preview
                            .frame(height: landscape ? nil : min(220, geometry.size.height * 0.25))
                        VStack(spacing: 8) {
                            controls
                            SubtitleEditor(model: model)
                        }
                        .frame(width: landscape ? 335 : nil)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(white: 0.06).ignoresSafeArea())
        .onChange(of: scenePhase) { phase in
            if phase != .active { model.saveRecovery() }
        }
        .alert("Otomatik kayıt bulundu", isPresented: $model.offerRecovery) {
            Button("Kurtar", action: model.recover)
            Button("Sil", role: .destructive, action: model.discardRecovery)
        } message: {
            Text("Son düzenlemeleri yeni bir ASS belgesi olarak açabilirsiniz.")
        }
        .sheet(isPresented: $showStyles) { StyleManager(model: model) }
        .confirmationDialog("Kaydedilmemiş değişiklikler var", isPresented: $confirmDiscard,
                            titleVisibility: .visible) {
            Button("Değişiklikleri bırak", role: .destructive) { replaceConfirmed() }
            Button("İptal", role: .cancel) {}
        }
        .fileExporter(isPresented: $showExporter, document: exportFile,
                      contentType: exportingSRT ? ASSFile.srt : ASSFile.type,
                      defaultFilename: exportingSRT ? "SubForge.srt" : model.subtitleURL?.lastPathComponent ?? "SubForge.ass") { result in
            switch result {
            case .success(let url):
                if exportingSRT {
                    model.statusMessage = "SRT dışa aktarıldı • \(url.lastPathComponent)"
                } else if let exportFile { model.saved(url, script: exportFile.script) }
            case .failure(let error):
                model.editError = error.localizedDescription
            }
        }
        .alert("Altyazı", isPresented: Binding(
            get: { model.editError != nil },
            set: { if !$0 { model.editError = nil } }
        )) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(model.editError ?? "")
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: choosingVideo ? [.movie] : [ASSFile.type, ASSFile.srt]
        ) { result in
            switch result {
            case .success(let url):
                if choosingVideo {
                    model.loadVideo(url: url)
                } else {
                    model.loadASS(url: url)
                }
            case .failure(let error):
                model.statusMessage = error.localizedDescription
            }
        }
    }

    private var preview: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width, geometry.size.height * model.aspectRatio)
            let size = CGSize(
                width: (width * displayScale).rounded() / displayScale,
                height: (width / model.aspectRatio * displayScale).rounded() / displayScale
            )
            ZStack {
                if model.hasVideo {
                    VideoPlayerContainer(player: model.player)
                } else {
                    testCanvas
                }
                if let image = model.subtitleImage {
                    Image(decorative: image, scale: 1.0)
                        .resizable()
                        .allowsHitTesting(false)
                }
                if visual, let line = Binding($model.draft) {
                    VisualEditor(model: model, line: line, tool: $tool, size: size)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { resize(size) }
            .onChange(of: size) { resize($0) }
        }
    }

    private func resize(_ size: CGSize) {
        model.updateFrameSize(
            width: Int((size.width * displayScale).rounded()),
            height: Int((size.height * displayScale).rounded())
        )
    }

    private var testCanvas: some View {
        Canvas { context, size in
            var grid = Path()
            for x in stride(from: CGFloat.zero, to: size.width, by: 24) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: CGFloat.zero, to: size.height, by: 24) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
        }
        .background(LinearGradient(
            colors: [Color(red: 0.10, green: 0.16, blue: 0.21), Color(white: 0.05)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ))
    }

    private var controls: some View {
        VStack(spacing: 4) {
            HStack {
                Text(timecode(model.currentTimeMs))
                Spacer()
                Text(timecode(model.durationMs))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline.monospacedDigit())

            Slider(
                value: Binding(
                    get: { Double(model.currentTimeMs) },
                    set: { model.seek(to: Int64($0.rounded())) }
                ),
                in: ClosedRange(uncheckedBounds: (0, Double(model.durationMs)))
            )
            .accessibilityLabel("Zaman çizelgesi")
            .accessibilityValue(timecode(model.currentTimeMs))

            HStack(spacing: 10) {
                Button { model.togglePlayback() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 48, height: 48)
                        .background(.mint, in: Circle())
                        .foregroundStyle(.black)
                }
                .accessibilityLabel(model.isPlaying ? "Duraklat" : "Oynat")

                Button { openPicker(video: true) } label: {
                    Label("Video Seç", systemImage: "video")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                Button { replaceDocument(new: false) } label: {
                    Label("ASS / SRT", systemImage: "captions.bubble")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .disabled(model.draft != nil)
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.mint)

            if model.draft == nil {
                Text(model.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .tint(.mint)
    }

    private func export(srt: Bool = false) {
        exportingSRT = srt
        exportFile = ASSFile(script: srt ? SubRip.export(model.document) : model.document.script)
        showExporter = true
    }

    private func replaceDocument(new: Bool) {
        creatingNew = new
        if model.hasChanges { confirmDiscard = true } else { replaceConfirmed() }
    }

    private func replaceConfirmed() {
        if creatingNew { model.newDocument() } else { openPicker(video: false) }
    }

    private func openPicker(video: Bool) {
        choosingVideo = video
        showImporter = true
    }

    private func timecode(_ milliseconds: Int64) -> String {
        let seconds = Int(milliseconds / 1000)
        return String(
            format: "%02d:%02d:%02d.%03d",
            seconds / 3600, seconds / 60 % 60, seconds % 60, Int(milliseconds % 1000)
        )
    }
}

struct VideoPlayerContainer: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        let layer = view.layer as! AVPlayerLayer
        layer.videoGravity = .resize
        layer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        (view.layer as! AVPlayerLayer).player = player
    }
}
