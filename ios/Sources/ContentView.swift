import AVFoundation
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ASSFile: FileDocument {
    static let type = UTType(filenameExtension: "ass", conformingTo: .data) ?? .data
    static let srt = UTType(filenameExtension: "srt", conformingTo: .data) ?? .data
    static var readableContentTypes: [UTType] { [type, srt, .plainText] }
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
    @AppStorage("appearance") private var appearance = "system"
    @State private var home = true
    @State private var started = false
    @State private var fullscreen = false
    @State private var hideControls = false
    @State private var showTracks = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var videoSource = false
    @StateObject private var downloads = Downloads()
    @State private var showDownloads = false
    @State private var gallery = false
    @State private var movie: PhotosPickerItem?
    @State private var importingMovie = false
    @State private var choosingVideo = false
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var exportFile: ASSFile?
    @State private var exportingSRT = false
    @State private var confirmDiscard = false
    @State private var creatingNew = false
    @State private var showStyles = false
    @State private var showProperties = false
    @State private var showFilters = false
    @State private var showFonts = false
    @State private var showFrame = false
    @State private var visual = false
    @State private var tool: VisualTool = .position
    @State private var beforeVisual = ""

    var body: some View {
        Group {
            if home {
                StartView(resumeTitle: started ? ui("Düzenlemeye dön") : ui("Örneği incele"), resume: {
                    started = true
                    home = false
                }, create: { replaceDocument(new: true) },
                subtitles: { replaceDocument(new: false) }, video: { videoSource = true },
                storage: downloads.storage, library: { showDownloads = true })
            } else if fullscreen {
                fullPlayer
            } else {
                workspace
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: home)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: fullscreen)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: visual)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.draft?.id)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hideControls)
        .overlay {
            if model.openingMKV {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView(ui("MKV açılıyor", "Opening MKV"))
                        Button(ui("İptal")) { model.cancelVideoLoad() }
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            } else if importingMovie {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack {
                        ProgressView(ui("Video alınıyor"))
                        Button(ui("İptal")) { movie = nil; importingMovie = false }
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .confirmationDialog(ui("Video aç"), isPresented: $videoSource) {
            Button(ui("Fotoğraflar")) { gallery = true }
            Button(ui("Dosyalar")) { openPicker(video: true) }
            Button(ui("Video arşivi ve torrent", "Video library and torrents")) { showDownloads = true }
        }
        .sheet(isPresented: $showDownloads) {
            DownloadView(downloads: downloads, model: model) { video in
                if model.libraryVideo?.id == video.id { home = false }
                else { openVideo(video.url, video: video) }
            }
        }
        .photosPicker(isPresented: $gallery, selection: $movie, matching: .videos, preferredItemEncoding: .current)
        .task(id: movie) {
            guard let selected = movie else { return }
            importingMovie = true
            defer {
                if !Task.isCancelled { importingMovie = false; movie = nil }
            }
            do {
                guard let file = try await selected.loadTransferable(type: GalleryVideo.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: file.url)
                    return
                }
                model.loadVideo(url: file.url, temporary: true)
            } catch {
                if !Task.isCancelled { model.editError = ui("Fotoğraflar’dan video alınamadı.") }
            }
        }
        .sheet(isPresented: $showTracks) {
            if let url = model.videoURL { TrackPicker(model: model, url: url) }
        }
        .onChange(of: model.videoURL) { url in
            if home, url != nil {
                if !started && model.libraryVideo == nil { model.newDocument() }
                started = true
                home = false
                showTracks = !model.restoredVideo
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { model.saveRecovery() }
            if phase == .background { downloads.protect() }
            if phase == .active { downloads.endBackground() }
        }
        .alert(ui("Otomatik kayıt bulundu"), isPresented: $model.offerRecovery) {
            Button(ui("Kurtar")) { model.recover(); started = true; home = false }
            Button(ui("Sil"), role: .destructive, action: model.discardRecovery)
        } message: {
            Text(ui("Son düzenlemeleri yeni bir ASS belgesi olarak açabilirsiniz."))
        }
        .sheet(isPresented: $showStyles) { StyleManager(model: model) }
        .sheet(isPresented: $showProperties) { ProjectProperties(model: model) }
        .sheet(isPresented: $showFilters) {
            FilteredExport(document: model.document, time: model.currentTimeMs)
        }
        .sheet(isPresented: $showFonts) { ProjectFonts(document: model.document) }
        .sheet(isPresented: $showFrame) {
            if let url = model.videoURL {
                FramePreview(url: url, time: model.currentTimeMs, overlay: model.subtitleImage, mkvImage: model.mkvImage)
            }
        }
        .confirmationDialog(ui("Kaydedilmemiş değişiklikler var"), isPresented: $confirmDiscard,
                            titleVisibility: .visible) {
            Button(ui("Değişiklikleri bırak"), role: .destructive) { replaceConfirmed() }
            Button(ui("İptal"), role: .cancel) {}
        }
        .fileExporter(isPresented: $showExporter, document: exportFile,
                      contentType: exportingSRT ? ASSFile.srt : ASSFile.type,
                      defaultFilename: exportingSRT ? "AdraSubs.srt" : model.subtitleURL?.lastPathComponent ?? "AdraSubs.ass") { result in
            switch result {
            case .success(let url):
                if exportingSRT {
                    model.statusMessage = ui("SRT dışa aktarıldı • \(url.lastPathComponent)", "Exported SRT • \(url.lastPathComponent)")
                } else if let exportFile { model.saved(url, script: exportFile.script) }
            case .failure(let error):
                model.editError = error.localizedDescription
            }
        }
        .alert(ui("Altyazı"), isPresented: Binding(
            get: { model.editError != nil },
            set: { if !$0 { model.editError = nil } }
        )) {
            Button(ui("Tamam"), role: .cancel) {}
        } message: {
            Text(model.editError ?? "")
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: choosingVideo ? [.movie, UTType(filenameExtension: "mkv") ?? .data] : ASSFile.readableContentTypes
        ) { result in
            switch result {
            case .success(let url):
                if choosingVideo {
                    if home && model.videoURL == url {
                        home = false
                        showTracks = true
                    } else { openVideo(url) }
                } else {
                    if model.loadASS(url: url) { started = true; home = false }
                }
            case .failure(let error):
                model.statusMessage = error.localizedDescription
            }
        }
    }

    private func openVideo(_ url: URL, video: LibraryVideo? = nil) {
        model.loadVideo(url: url, video: video)
    }

    private var fullPlayer: some View {
        preview
            .background(.black)
            .contentShape(Rectangle())
            .onTapGesture { hideControls.toggle() }
            .overlay(alignment: .topTrailing) {
                if !hideControls {
                    Button { fullscreen = false } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .frame(width: 48, height: 48).background(.black.opacity(0.7), in: Circle())
                    }.accessibilityLabel(ui("Tam ekrandan çık")).padding(8)
                }
            }
            .overlay(alignment: .bottom) {
                if !hideControls { controls.padding(.horizontal).background(.black.opacity(0.75)) }
            }
            .foregroundStyle(.white).tint(.white)
            .background(Color.black.ignoresSafeArea())
            .statusBarHidden()
    }

    private var workspace: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > 550
            VStack(spacing: 8) {
                if visual, let draft = model.draftBinding {
                    HStack {
                        Button(ui("İptal")) { draft.wrappedValue.text = beforeVisual; visual = false }
                        Spacer()
                        Menu {
                            Picker(ui("Araç"), selection: $tool) {
                                ForEach(VisualTool.allCases) { Text(ui($0.rawValue)).tag($0) }
                            }
                            if tool.keys.contains("clip") {
                                Button(ui("Maskeyi ters çevir")) {
                                    let text = draft.wrappedValue.text
                                    let inverse = ASSOverrides.value("iclip", in: text)
                                    if let value = inverse ?? ASSOverrides.value("clip", in: text) {
                                        let name = inverse == nil ? "iclip" : "clip"
                                        draft.wrappedValue.text = ASSOverrides.setting("\\\(name)(\(value))", replacing: tool.keys, in: text)
                                    }
                                }
                            }
                            Button(ui("Etiketi kaldır")) {
                                draft.wrappedValue.text = ASSOverrides.setting("", replacing: tool.keys, in: draft.wrappedValue.text)
                            }
                        } label: {
                            Label(ui(tool.rawValue), systemImage: "chevron.down")
                        }
                        Spacer()
                        Button(ui("Bitti")) { visual = false }.bold()
                    }
                    preview
                    VisualTimeSlider(model: model, clock: model.clock, line: draft.wrappedValue)
                    VisualToolBar(tool: $tool)
                } else {
                    if let line = model.draft {
                        HStack {
                            Button(ui("İptal"), action: model.cancelEdit).frame(minHeight: 44)
                            Spacer()
                            Button {
                                beforeVisual = line.text
                                visual = true
                            } label: {
                                Label(ui("Görsel"), systemImage: "move.3d").frame(minHeight: 44)
                            }
                            .disabled(!line.isValid)
                            Spacer()
                            Button(ui("Uygula")) { model.apply([line]) }
                                .buttonStyle(.borderedProminent)
                                .disabled(!line.isValid)
                        }
                        .font(.subheadline.weight(.semibold))
                    } else {
                        projectBar
                    }

                    let layout = landscape
                        ? AnyLayout(HStackLayout(spacing: 20))
                        : AnyLayout(VStackLayout(spacing: 4))
                    layout {
                        preview
                            .frame(height: landscape ? nil : min(220, geometry.size.height * (model.draft == nil ? 0.28 : 0.22)))
                            .background(.black, in: RoundedRectangle(cornerRadius: 12))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(alignment: .topTrailing) {
                                Button { hideControls = false; fullscreen = true } label: {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .foregroundStyle(.white).frame(width: 44, height: 44)
                                        .background(.black.opacity(0.55), in: Circle())
                                }.accessibilityLabel(ui("Tam ekran"))
                            }
                        VStack(spacing: 2) {
                            controls
                            SubtitleEditor(model: model)
                        }
                        .frame(width: landscape ? 335 : nil)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private var preview: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width, geometry.size.height * model.aspectRatio)
            let size = CGSize(
                width: (width * displayScale).rounded() / displayScale,
                height: (width / model.aspectRatio * displayScale).rounded() / displayScale
            )
            ZStack {
                if !model.hasVideo { testCanvas }
                VideoSurface(images: model.images, player: model.hasVideo ? model.player : nil)
                if visual, let line = model.draftBinding {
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

    private var projectBar: some View {
        HStack(spacing: 4) {
            Button { model.pause(); model.saveRecovery(); home = true } label: {
                Image(systemName: "house").frame(width: 44, height: 44)
            }.accessibilityLabel(ui("Ana sayfa"))
            VStack(alignment: .leading, spacing: 1) {
                Text(model.subtitleURL?.lastPathComponent ?? model.libraryVideo?.url.lastPathComponent ?? "AdraSubs")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Text(model.statusMessage).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if downloads.folder != nil {
                Button { showDownloads = true } label: {
                    Image(systemName: "arrow.down.circle").frame(width: 40, height: 44)
                }.accessibilityLabel("Torrent")
            }
            Button { showStyles = true } label: {
                Image(systemName: "paintbrush").frame(width: 44, height: 44)
            }
            .accessibilityLabel(ui("Stiller"))
            Menu {
                Picker(ui("Görünüm"), selection: $appearance) {
                    Text(ui("Sistem")).tag("system")
                    Text(ui("Açık")).tag("light")
                    Text(ui("Koyu")).tag("dark")
                }
            } label: {
                Image(systemName: "circle.lefthalf.filled").frame(width: 44, height: 44)
            }
            .accessibilityLabel(ui("Görünüm"))
            Menu {
                Button(ui("Yeni .ass")) { replaceDocument(new: true) }
                Button(ui("Proje bilgileri")) { showProperties = true }
                Button(ui("Proje fontları", "Project fonts")) { showFonts = true }
                Button(ui("Altyazı aç")) { replaceDocument(new: false) }
                Button(ui("Video aç")) { videoSource = true }
                if model.hasVideo { Button(ui("Videodan altyazı çıkar")) { showTracks = true } }
                Divider()
                Button(ui("Kaydet")) {
                    if model.subtitleURL == nil { export() } else { model.save() }
                }
                Button(ui("Farklı kaydet")) { export() }
                Button(ui("Filtreli dışa aktar", "Export with filters")) { showFilters = true }
                Button(ui("SRT dışa aktar")) { export(srt: true) }
                    .disabled(model.document.lines.isEmpty)
            } label: {
                Label(ui("Dosya"), systemImage: model.hasChanges ? "doc.badge.ellipsis" : "doc")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            PlaybackBar(model: model, clock: model.clock, showFrame: $showFrame)
            if model.draft == nil && !fullscreen {
                HStack(spacing: 10) {
                    Button { videoSource = true } label: {
                        Label(ui("Video aç"), systemImage: "video")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Button { replaceDocument(new: false) } label: {
                        Label(ui("Altyazı aç"), systemImage: "captions.bubble")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                .overlay { Rectangle().fill(Color(uiColor: .separator)).frame(width: 1, height: 22) }
            }
        }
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
        if home && model.libraryVideo != nil { model.closeVideo() }
        if creatingNew { model.newDocument(); started = true; home = false } else { openPicker(video: false) }
    }

    private func openPicker(video: Bool) {
        choosingVideo = video
        showImporter = true
    }

}

@MainActor
private struct PlaybackBar: View {
    @ObservedObject var model: PlayerViewModel
    @ObservedObject var clock: PlaybackClock
    @Binding var showFrame: Bool
    @State private var resumeAfterDrag = false
    @State private var jump = false
    @State private var destination = ""

    var body: some View {
        HStack(spacing: 10) {
            Button(action: model.togglePlayback) {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(model.isPlaying ? ui("Duraklat") : ui("Oynat"))
            Slider(value: Binding(
                get: { Double(clock.time) },
                set: { model.seek(to: Int64($0.rounded())) }
            ), in: 0...Double(max(1, model.durationMs)), onEditingChanged: { editing in
                if editing {
                    resumeAfterDrag = model.isPlaying
                    if resumeAfterDrag { model.pause() }
                } else if resumeAfterDrag {
                    resumeAfterDrag = false
                    model.togglePlayback()
                }
            })
            .accessibilityLabel(ui("Zaman çizelgesi"))
            .accessibilityValue(timecode(clock.time))
            Menu {
                Button(ui("Zamana git", "Jump to time")) { destination = ""; jump = true }
                Button(ui("Önceki altyazı", "Previous subtitle")) { model.jumpSubtitle(forward: false) }
                Button(ui("Sonraki altyazı", "Next subtitle")) { model.jumpSubtitle(forward: true) }
                if model.hasVideo {
                    Button(ui("Kareyi paylaş", "Share frame")) {
                        model.pause()
                        showFrame = true
                    }
                }
            } label: {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(SubtitleLine.timestamp(clock.time)).bold()
                    Text(SubtitleLine.timestamp(model.durationMs)).foregroundStyle(.secondary)
                }.font(.caption.monospacedDigit()).frame(minHeight: 44)
            }
            .alert(ui("Zamana git", "Jump to time"), isPresented: $jump) {
                TextField("90.50 / 0:01:30.50", text: $destination)
                Button(ui("Git", "Go")) {
                    if let time = SubtitleLine.enteredSeconds(destination) ?? SubtitleLine.milliseconds(destination),
                       time <= model.durationMs { model.seek(to: time) }
                    else { model.editError = ui("Geçersiz zaman", "Invalid time") }
                }
                Button(ui("İptal"), role: .cancel) {}
            }
        }
    }

    private func timecode(_ milliseconds: Int64) -> String {
        let seconds = Int(milliseconds / 1000)
        return String(
            format: "%02d:%02d:%02d.%03d",
            seconds / 3600, seconds / 60 % 60, seconds % 60, Int(milliseconds % 1000)
        )
    }
}

@MainActor
private struct VisualTimeSlider: View {
    let model: PlayerViewModel
    @ObservedObject var clock: PlaybackClock
    let line: SubtitleLine

    var body: some View {
        Slider(value: Binding(get: { Double(clock.time) }, set: { model.seek(to: Int64($0.rounded())) }),
               in: Double(line.start)...Double(max(line.start + 1, line.end)))
    }
}

struct VideoSurface: View {
    @ObservedObject var images: PreviewImages
    let player: AVPlayer?

    var body: some View {
        ZStack {
            if let image = images.video {
                Image(decorative: image, scale: 1).resizable()
            } else if let player {
                VideoPlayerContainer(player: player)
            }
            if let image = images.subtitles {
                Image(decorative: image, scale: 1).resizable().allowsHitTesting(false)
            }
        }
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
