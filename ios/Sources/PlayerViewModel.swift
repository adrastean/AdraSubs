import AVFoundation
import QuartzCore
import SwiftUI

@MainActor
final class PlaybackClock: ObservableObject {
    @Published var time: Int64 = 0
}

@MainActor
final class PreviewImages: ObservableObject {
    @Published var video: CGImage?
    @Published var subtitles: CGImage?
}

@MainActor
final class PlayerViewModel: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var document = SubtitleDocument(LibAssRenderer.sampleASS) {
        didSet { refreshHighlights() }
    }
    private var editSession = UUID()
    @Published private(set) var draft: SubtitleLine? {
        didSet {
            if draft == nil { editSession = UUID() }
            if draft == nil && looping { pause() }
            schedulePreview()
            autosave()
        }
    }

    // Text inputs can finish reading or writing after their editor has disappeared.
    var draftBinding: Binding<SubtitleLine>? {
        guard let snapshot = draft else { return nil }
        let session = editSession
        return Binding(get: {
            self.editSession == session ? self.draft ?? snapshot : snapshot
        }, set: { value in
            guard self.editSession == session, self.draft?.id == value.id else { return }
            self.draft = value
        })
    }
    @Published var editError: String?
    @Published private(set) var subtitleURL: URL?
    private var savedScript = LibAssRenderer.sampleASS
    var hasChanges: Bool { document.script != savedScript }
    @Published var offerRecovery = false
    private let recoveryURL: URL = {
        let directory = URL.applicationSupportDirectory
        let old = directory.appendingPathComponent("SubForge-Recovery.ass")
        let current = directory.appendingPathComponent("AdraSubs-Recovery.ass")
        return FileManager.default.fileExists(atPath: old.path) ? old : current
    }()
    private var recoveryTask: Task<Void, Never>?
    private var template: String { LibAssRenderer.sampleASS.components(separatedBy: "Dialogue:").first ?? "" }

    private(set) var libraryVideo: LibraryVideo?
    private(set) var restoredVideo = false

    private var editingScript: String {
        if let draft, draft.isValid { return document.scriptReplacing(draft, with: [draft]) }
        return document.script
    }

    func autosave() {
        recoveryTask?.cancel()
        guard !offerRecovery else { return }
        if libraryVideo == nil && !hasChanges && draft == nil {
            discardRecovery()
            return
        }
        recoveryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 700_000_000) } catch { return }
            self?.saveRecovery()
        }
    }

    func saveRecovery() {
        guard !offerRecovery else { return }
        let script = editingScript
        if let libraryVideo {
            do { try libraryVideo.save(script: script, position: currentTimeMs) }
            catch { editError = error.localizedDescription }
            return
        }
        guard script != savedScript else { return }
        do {
            try FileManager.default.createDirectory(at: recoveryURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data(script.utf8).write(to: recoveryURL, options: .atomic)
        } catch {
            statusMessage = ui("Otomatik kayıt başarısız • \(error.localizedDescription)", "Autosave failed • \(error.localizedDescription)")
        }
    }

    func discardRecovery() {
        offerRecovery = false
        if FileManager.default.fileExists(atPath: recoveryURL.path) {
            do { try FileManager.default.removeItem(at: recoveryURL) }
            catch { statusMessage = error.localizedDescription }
        }
    }

    func recover() {
        offerRecovery = false
        do {
            let content = try String(contentsOf: recoveryURL, encoding: .utf8)
            guard install(SubtitleDocument(content)) else { return }
            resetHistory()
            subtitleURL = nil
            savedScript = ""
            statusMessage = ui("Otomatik kayıt kurtarıldı • Farklı Kaydet ile kaydedin")
        } catch { editError = error.localizedDescription }
    }

    func newDocument() {
        guard install(SubtitleDocument(template)) else { return }
        resetHistory()
        subtitleURL = nil
        savedScript = template
        autosave()
        statusMessage = ui("Yeni altyazı")
    }

    private func resetHistory() {
        draft = nil
        undoStack.removeAll()
        redoStack.removeAll()
    }

    func saved(_ url: URL, script: String) {
        subtitleURL = url
        savedScript = script
        autosave()
        statusMessage = ui("Kaydedildi • \(url.lastPathComponent)", "Saved • \(url.lastPathComponent)")
    }

    func save() {
        guard let url = subtitleURL else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let script = document.script
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing,
                                       error: &coordinationError) { destination in
            do {
                let original = try String(contentsOf: destination, encoding: .utf8)
                guard original == savedScript else {
                    editError = ui("Dosya dışarıda değiştirildi. Farklı Kaydet ile bir kopya oluşturun.")
                    return
                }
                try Data(script.utf8).write(to: destination, options: .atomic)
                saved(url, script: script)
            } catch { writeError = error }
        }
        if let error = writeError ?? coordinationError {
            editError = ui("Kaydedilemedi • \(error.localizedDescription)", "Save failed • \(error.localizedDescription)")
        }
    }
    @Published private var undoStack: [SubtitleDocument] = []
    @Published private var redoStack: [SubtitleDocument] = []
    private var previewTask: Task<Void, Never>?

    var canUndo: Bool { !undoStack.isEmpty && draft == nil }
    var canRedo: Bool { !redoStack.isEmpty && draft == nil }

    private func schedulePreview() {
        guard draft?.isValid == true else {
            previewTask?.cancel()
            previewTask = nil
            return
        }
        guard previewTask == nil else { return }
        previewTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 40_000_000)
            } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.previewTask = nil
            guard let draft = self.draft else { return }
            let preview = self.document.scriptReplacing(draft, with: [draft])
            if self.renderer?.loadScript(preview) == true {
                self.subtitleImage = self.renderer?.renderFrame(atMs: self.previewTime).image
            }
        }
    }

    func cancelEdit() {
        if install(document) { draft = nil }
    }

    func undo() {
        guard canUndo, let previous = undoStack.last else { return }
        let current = document
        guard install(previous) else { return }
        undoStack.removeLast()
        redoStack.append(current)
        statusMessage = ui("İşlem geri alındı")
    }

    func redo() {
        guard canRedo, let next = redoStack.last else { return }
        let current = document
        guard install(next) else { return }
        redoStack.removeLast()
        undoStack.append(current)
        statusMessage = ui("İşlem yinelendi")
    }

    var playhead: Int64 { currentTimeMs / 10 * 10 }

    func edit(_ line: SubtitleLine) {
        pause()
        seek(to: line.start)
        draft = line
    }

    func addLine() {
        pause()
        draft = document.newLine(at: playhead)
        if draft == nil { editError = ui("Bu dosyanın Events biçimi düzenlenemiyor.") }
    }

    func apply(_ replacements: [SubtitleLine], removing next: SubtitleLine? = nil) {
        guard let draft else { return }
        guard replacements.allSatisfy(\.isValid) else {
            editError = ui("Bitiş başlangıçtan sonra olmalı.")
            return
        }
        let script = document.scriptReplacing(draft, with: replacements, alsoRemoving: next)
        commitEdit(script)
    }

    func shiftAll(by delta: Int64, selection: Set<Int> = []) {
        guard let script = document.shifted(by: delta, selection: selection) else {
            editError = ui("Kaydırma, bir satırı geçerli zaman aralığının dışına taşıyor.")
            return
        }
        commitEdit(script)
    }

    @Published var savedStyles = UserDefaults.standard.dictionary(forKey: "savedStyles") as? [String: [String: String]] ?? [:] {
        didSet { UserDefaults.standard.set(savedStyles, forKey: "savedStyles") }
    }

    func commitEdit(_ script: String, keepingDraft: Bool = false) {
        commitEdit(SubtitleDocument(script), keepingDraft: keepingDraft)
    }

    func commitTranslation(id: Int, text: String) {
        guard let updated = document.replacingText(id: id, with: text) else { return }
        commitEdit(updated, keepingDraft: false)
    }

    private func commitEdit(_ updated: SubtitleDocument, keepingDraft: Bool) {
        let previous = document
        guard install(updated) else { return }
        if previous.script != updated.script {
            undoStack.append(previous)
            if undoStack.count > 30 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
        if keepingDraft { schedulePreview() } else { self.draft = nil }
        statusMessage = ui("Düzenleme uygulandı")
    }

    private func install(_ updated: SubtitleDocument) -> Bool {
        guard renderer?.loadScript(updated.script) == true else {
            editError = ui("Altyazı okunamadı.")
            return false
        }
        document = updated
        autosave()
        if !hasVideo {
            durationMs = max(15_000, updated.lines.map(\.end).max() ?? 0)
            if currentTimeMs > durationMs { seek(to: durationMs) }
        }
        subtitleImage = renderer?.renderFrame(atMs: previewTime).image
        return true
    }

    @Published private(set) var isPlaying = false
    @Published private(set) var hasVideo = false
    @Published private(set) var aspectRatio: CGFloat = 16 / 9
    @Published private(set) var durationMs: Int64 = 15_000
    let clock = PlaybackClock()
    let images = PreviewImages()
    private var highlightRange: Range<Int64> = 0..<0
    @Published private(set) var activeLines: Set<Int> = []
    private(set) var currentTimeMs: Int64 {
        get { clock.time }
        set {
            guard newValue != clock.time else { return }
            clock.time = newValue
            if !highlightRange.contains(newValue) { refreshHighlights() }
        }
    }
    private func refreshHighlights() {
        let time = currentTimeMs
        var start: Int64 = 0, end = Int64.max
        var ids = Set<Int>()
        for line in document.lines {
            if line.start <= time && time < line.end { ids.insert(line.id) }
            if line.start > time { end = min(end, line.start) } else { start = max(start, line.start) }
            if line.end > time { end = min(end, line.end) } else { start = max(start, line.end) }
        }
        highlightRange = start..<end
        if ids != activeLines { activeLines = ids }
    }
    private(set) var subtitleImage: CGImage? {
        get { images.subtitles }
        set { images.subtitles = newValue }
    }
    @Published var statusMessage = ui("Örnek altyazı")

    private let renderer = LibAssRenderer(frameWidth: 1280, frameHeight: 720)
    private var timer: Timer?
    private var startTime: CFTimeInterval = 0
    @Published private(set) var videoURL: URL?
    private(set) var mkvSource: URL?
    private var mkv: MKVPlayback?
    private(set) var mkvImage: CGImage? {
        get { images.video }
        set { images.video = newValue }
    }
    private var previewWidth = 1920
    private var mkvFrameTime: Int64 = 0
    private var frameRequest = 0
    private var queuedSteps: [Int] = []
    private var stepping = false
    @Published private(set) var openingMKV = false
    private var scopedVideoURL: URL?
    private var temporaryMovie: URL?
    @Published private(set) var looping = false
    private var timeObserver: Any?
    private var playbackEnd: Int64?

    func playSelection(from start: Int64, to end: Int64) {
        pause()
        guard start < end, start < durationMs else { return }
        seek(to: start)
        playbackEnd = min(end, durationMs)
        togglePlayback()
    }

    func stepFrame(_ direction: Int) {
        pause()
        if mkv != nil {
            queuedSteps.append(direction)
            stepMKV()
            return
        }
        guard let item = player.currentItem else { return }
        item.step(byCount: direction)
    }

    private func stepMKV() {
        guard let mkv, !stepping, !queuedSteps.isEmpty else { return }
        stepping = true
        frameRequest += 1
        let request = frameRequest
        mkv.show(mkvFrameTime, step: queuedSteps.removeFirst()) { [weak self] time, image in
            guard let self, self.frameRequest == request else { return }
            self.stepping = false
            self.mkvFrameTime = time
            self.currentTimeMs = time
            if let image, image !== self.mkvImage { self.mkvImage = image }
            self.render()
            self.stepMKV()
        }
    }

    private func resetSteps() {
        queuedSteps.removeAll()
        stepping = false
        frameRequest += 1
    }

    func toggleLoop() {
        guard let draft, draft.isValid, draft.start < durationMs else { return }
        if looping { pause(); return }
        seek(to: draft.start)
        if !isPlaying { togglePlayback() }
        looping = true
    }
    private var videoLoad: Task<Void, Never>?
    private var pendingSeek: Int64?

    init() {
        refreshHighlights()
        offerRecovery = FileManager.default.fileExists(atPath: recoveryURL.path)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 60), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.hasVideo, self.mkv == nil, !self.isPlaying, self.pendingSeek == nil,
                      time.seconds.isFinite else { return }
                let position = max(0, min(self.durationMs, Int64((time.seconds * 1000).rounded())))
                guard position != self.currentTimeMs else { return }
                self.currentTimeMs = position
                self.render()
            }
        }
        guard renderer?.loadScript(LibAssRenderer.sampleASS) == true else {
            statusMessage = ui("libass başlatılamadı.")
            return
        }
        render()
    }

    deinit {
        recoveryTask?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        previewTask?.cancel()
        timer?.invalidate()
        videoLoad?.cancel()
        scopedVideoURL?.stopAccessingSecurityScopedResource()
        if let temporaryMovie { try? FileManager.default.removeItem(at: temporaryMovie) }
    }

    func updateFrameSize(width: Int, height: Int) {
        previewWidth = max(640, min(1920, width))
        renderer?.updateFrameSize(width: width, height: height)
        render()
    }

    func refreshFonts() {
        renderer?.refreshFonts()
        render()
    }

    func togglePlayback() {
        if isPlaying {
            pause()
            return
        }
        if currentTimeMs >= durationMs { seek(to: 0) }
        isPlaying = true
        if hasVideo {
            #if os(iOS)
            let audio = AVAudioSession.sharedInstance()
            try? audio.setCategory(.playback, mode: .moviePlayback)
            try? audio.setActive(true)
            #endif
            if let mkv { resetSteps(); mkv.play(at: currentTimeMs) }
            else { player.play() }
        } else {
            startTime = CACurrentMediaTime() - Double(currentTimeMs) / 1000
        }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func pause() {
        let wasPlaying = isPlaying
        playbackEnd = nil
        looping = false
        player.pause()
        mkv?.stop()
        #if os(iOS)
        if hasVideo { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
        timer?.invalidate()
        timer = nil
        if wasPlaying {
            isPlaying = false
            if mkv != nil { showMKV(at: currentTimeMs) }
        }
    }

    func jumpSubtitle(forward: Bool) {
        let starts = document.lines.lazy.map(\.start).filter { $0 <= self.durationMs }
        let target = forward ? starts.filter { $0 > self.currentTimeMs }.min() : starts.filter { $0 < self.currentTimeMs }.max()
        if let target { seek(to: target) }
    }

    func seek(to milliseconds: Int64) {
        currentTimeMs = min(max(0, milliseconds), durationMs)
        if let mkv {
            resetSteps()
            if isPlaying { mkv.play(at: currentTimeMs) }
            showMKV(at: currentTimeMs)
        } else if hasVideo {
            let target = currentTimeMs
            pendingSeek = target
            let time = CMTime(value: target, timescale: 1000)
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in
                    if self?.pendingSeek == target {
                        self?.pendingSeek = nil
                    }
                }
            }
        } else {
            startTime = CACurrentMediaTime() - Double(currentTimeMs) / 1000
        }
        render()
    }

    private func showMKV(at time: Int64) {
        let request = frameRequest
        mkv?.show(time, width: isPlaying ? previewWidth : 1920) { [weak self] pts, image in
            guard let self, self.frameRequest == request else { return }
            guard pts != self.mkvFrameTime || image !== self.mkvImage else { return }
            self.mkvFrameTime = pts
            if let image, image !== self.mkvImage { self.mkvImage = image }
            self.render()
        }
    }

    private func tick() {
        if let mkv {
            currentTimeMs = min(durationMs, mkv.position())
            showMKV(at: currentTimeMs)
            if currentTimeMs == durationMs && !looping { pause() }
        } else if hasVideo {
            if let error = player.currentItem?.error {
                pause()
                statusMessage = error.localizedDescription
                return
            }
            guard pendingSeek == nil else { return }
            let seconds = player.currentTime().seconds
            guard seconds.isFinite else { return }
            currentTimeMs = min(durationMs, max(0, Int64((seconds * 1000).rounded())))
            if currentTimeMs == durationMs && !looping { pause() }
        } else {
            let elapsed = Int64((CACurrentMediaTime() - startTime) * 1000)
            currentTimeMs = looping || playbackEnd != nil ? max(0, elapsed) : max(0, elapsed) % durationMs
        }
        if let playbackEnd, currentTimeMs >= playbackEnd {
            pause()
            seek(to: playbackEnd)
            return
        }
        if looping {
            guard let draft, draft.isValid, draft.start < durationMs else { pause(); return }
            if currentTimeMs >= min(draft.end, durationMs) {
                seek(to: draft.start)
                if hasVideo && mkv == nil { player.play() }
                return
            }
        }
        if mkv == nil { render() }
    }

    private var previewTime: Int64 { mkv == nil ? currentTimeMs : mkvFrameTime }

    private func render() {
        guard let result = renderer?.renderFrame(atMs: previewTime), result.changed else {
            return
        }
        subtitleImage = result.image
    }

    func importEmbedded(_ script: String) {
        guard install(SubtitleDocument(script)) else { return }
        resetHistory()
        subtitleURL = nil
        savedScript = ""
        statusMessage = ui("\(document.lines.count) satır çıkarıldı", "\(document.lines.count) lines extracted")
        autosave()
    }

    var subtitleTemplate: String { template }

    func closeVideo() {
        cancelVideoLoad()
        resetSteps()
        libraryVideo = nil
        restoredVideo = false
        pause()
        player.replaceCurrentItem(with: nil)
        scopedVideoURL?.stopAccessingSecurityScopedResource()
        scopedVideoURL = nil
        if let temporaryMovie { try? FileManager.default.removeItem(at: temporaryMovie) }
        temporaryMovie = nil
        pendingSeek = nil
        videoURL = nil
        mkvSource = nil
        mkv = nil
        mkvImage = nil
        hasVideo = false
        aspectRatio = 16 / 9
        durationMs = max(15_000, document.lines.map(\.end).max() ?? 0)
        seek(to: 0)
    }

    func cancelVideoLoad() {
        videoLoad?.cancel()
        openingMKV = false
    }

    func loadVideo(url: URL, temporary: Bool = false, video: LibraryVideo? = nil) {
        cancelVideoLoad()
        openingMKV = url.pathExtension.lowercased() == "mkv"
        let isMKV = openingMKV
        statusMessage = ui("Video yükleniyor…")
        videoLoad = Task { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            var keepAccess = false
            defer {
                if !Task.isCancelled { self?.openingMKV = false }
                if temporary && !keepAccess { try? FileManager.default.removeItem(at: url) }
                if scoped && !keepAccess { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let direct = isMKV ? try await MKVPlayback.open(url) : nil
                let item: AVPlayerItem?
                let duration: Int64
                let aspect: CGFloat
                if let direct {
                    item = nil
                    duration = direct.video.duration
                    aspect = direct.video.aspect
                } else {
                    let asset = AVURLAsset(url: url)
                    let seconds = try await asset.load(.duration).seconds
                    let tracks = try await asset.loadTracks(withMediaType: .video)
                    guard let track = tracks.first, seconds.isFinite, seconds > 0 else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let size = try await track.load(.naturalSize)
                    let transform = try await track.load(.preferredTransform)
                    let displaySize = size.applying(transform)
                    guard abs(displaySize.width) > 0, abs(displaySize.height) > 0 else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    aspect = abs(displaySize.width / displaySize.height)
                    duration = max(1, Int64((seconds * 1000).rounded()))
                    let playerItem = AVPlayerItem(asset: asset)
                    if let group = try? await asset.loadMediaSelectionGroup(for: .legible), group.allowsEmptySelection {
                        playerItem.select(nil, in: group)
                    }
                    item = playerItem
                }
                guard let self, !Task.isCancelled else { return }
                self.pause()
                let session = try video?.read()
                let previous = self.libraryVideo
                try previous?.save(script: self.editingScript, position: self.currentTimeMs)
                if let video {
                    guard FileManager.default.fileExists(atPath: video.url.path) else { throw CocoaError(.fileNoSuchFile) }
                    if session != nil || previous != nil || (self.subtitleURL == nil && !self.hasChanges) {
                        let script = session?.script ?? self.template
                        guard self.install(SubtitleDocument(script)) else { return }
                        self.resetHistory()
                        self.subtitleURL = nil
                        self.savedScript = self.template
                    }
                }
                self.libraryVideo = video
                self.restoredVideo = session != nil
                if video != nil { self.discardRecovery() }
                self.autosave()
                self.player.replaceCurrentItem(with: item)
                self.scopedVideoURL?.stopAccessingSecurityScopedResource()
                if let old = self.temporaryMovie { try? FileManager.default.removeItem(at: old) }
                self.temporaryMovie = temporary ? url : nil
                self.scopedVideoURL = scoped ? url : nil
                self.resetSteps()
                self.mkv = direct
                self.mkvImage = direct?.first
                self.mkvFrameTime = 0
                self.mkvSource = isMKV ? url : nil
                self.videoURL = url
                keepAccess = true
                self.pendingSeek = nil
                self.aspectRatio = aspect
                self.durationMs = duration
                self.currentTimeMs = 0
                self.hasVideo = true
                if let session { self.seek(to: session.position) }
                self.statusMessage = ui("Video yüklendi • \(url.lastPathComponent)", "Video loaded • \(url.lastPathComponent)")
                self.render()
            } catch {
                if !Task.isCancelled {
                    self?.editError = ui("Video açılamadı • \(error.localizedDescription)", "Could not open video • \(error.localizedDescription)")
                }
            }
        }
    }

    func loadASS(url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let input = try String(contentsOf: url, encoding: .utf8)
            let ext = url.pathExtension.lowercased()
            let content: String
            switch ext {
            case "srt": content = try SubRip.parse(input, template: template)
            case "txt": content = try SubtitleDocument.fromText(input, template: template)
            default: content = input
            }
            guard install(SubtitleDocument(content)) else { return false }
            resetHistory()
            subtitleURL = ext == "ass" ? url : nil
            savedScript = subtitleURL == nil ? "" : content
            autosave()
            statusMessage = ui("Altyazı yüklendi • \(url.lastPathComponent)", "Subtitles loaded • \(url.lastPathComponent)")
            return true
        } catch {
            editError = ui("Altyazı açılamadı • \(error.localizedDescription)", "Could not open subtitles • \(error.localizedDescription)")
            return false
        }
    }
}
