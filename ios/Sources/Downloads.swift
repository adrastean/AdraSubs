import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
final class Downloads: ObservableObject {
    private let root = URL.applicationSupportDirectory.appendingPathComponent("Downloads")
    private var engine: TorrentDownload?
    private var background = UIBackgroundTaskIdentifier.invalid
    private var timer: Task<Void, Never>?
    @Published var link = ""
    @Published private(set) var status: DownloadStatus?
    @Published private(set) var busy = false
    @Published var error = ""
    @Published private(set) var folder: URL?
    private var source: Data = Data()
    private var address = ""

    @Published private(set) var videos: [LibraryVideo] = []
    var storage: String {
        ByteCountFormatter.string(fromByteCount: videos.reduce(Int64(0)) { $0 + $1.bytes }, countStyle: .file)
    }

    func delete(_ video: LibraryVideo) {
        do { try video.delete() } catch { self.error = error.localizedDescription }
        videos = LibraryVideo.list(in: root)
    }

    init() {
        videos = LibraryVideo.list(in: root)
        guard let id = UserDefaults.standard.string(forKey: "downloadID"), UUID(uuidString: id) != nil else { return }
        let url = root.appendingPathComponent(id)
        if FileManager.default.fileExists(atPath: url.appendingPathComponent("completed.json").path) {
            UserDefaults.standard.removeObject(forKey: "downloadID")
            return
        }
        guard let input = try? Data(contentsOf: url.appendingPathComponent("source")) else { return }
        folder = url
        if let saved = String(data: input, encoding: .utf8), saved.hasPrefix("magnet:?") || saved.hasPrefix("http") {
            address = saved
        } else { source = input }
    }

    var active: Bool { engine != nil && status?.state != "paused" && status?.state != "finished" && status?.state != "error" }

    func start(file: URL? = nil) {
        guard !busy, engine == nil else { return }
        error = ""
        do {
            if folder == nil {
                let id = UUID().uuidString
                let url = root.appendingPathComponent(id)
                if let file {
                    let access = file.startAccessingSecurityScopedResource()
                    defer { if access { file.stopAccessingSecurityScopedResource() } }
                    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard (1...8388608).contains(size) else { throw CocoaError(.fileReadCorruptFile) }
                    source = try Data(contentsOf: file)
                    address = ""
                } else {
                    address = link.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard address.hasPrefix("magnet:?") || address.hasPrefix("https://") || address.hasPrefix("http://")
                    else { throw CocoaError(.fileReadCorruptFile) }
                    source = Data()
                }
                try FileManager.default.createDirectory(at: url.appendingPathComponent("media"), withIntermediateDirectories: true)
                try (source.isEmpty ? Data(address.utf8) : source).write(to: url.appendingPathComponent("source"), options: .atomic)
                UserDefaults.standard.set(id, forKey: "downloadID")
                folder = url
            }
            guard let folder else { return }
            let job = TorrentDownload(folder: folder.appendingPathComponent("media").path)
            engine = job
            busy = true
            status = job.status()
            Task {
                let failure = await job.start(link: address, data: source)
                busy = false
                if !failure.isEmpty {
                    error = failure
                    engine = nil
                    status = nil
                    endBackground()
                    return
                }
                monitor()
            }
        } catch { self.error = error.localizedDescription }
    }

    private func monitor() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let engine else { return }
                let current = engine.status()
                status = current
                if current.state == "finished" || current.state == "paused" || current.state == "error" {
                    endBackground()
                    if current.state == "finished", let folder, !busy {
                        busy = true
                        _ = await engine.remove()
                        self.engine = nil
                        do {
                            try LibraryVideo.archive(current.files, in: folder)
                            videos = LibraryVideo.list(in: root)
                            UserDefaults.standard.removeObject(forKey: "downloadID")
                            self.folder = nil
                            status = nil
                            link = ""
                            address = ""
                            source = Data()
                            error = ""
                        } catch {
                            self.error = ui("Arşive eklenebilecek video bulunamadı.", "No accessible video to archive.")
                        }
                        busy = false
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 750_000_000)
            }
        }
    }

    func toggle() {
        guard !busy else { return }
        guard let engine else { start(); return }
        timer?.cancel()
        busy = true
        let resume = status?.state == "paused" || status?.state == "error"
        Task {
            error = resume ? await engine.resume() : await engine.pause()
            busy = false
            monitor()
        }
    }

    func remove() {
        guard !busy, let folder else { return }
        timer?.cancel()
        busy = true
        Task {
            if let engine { _ = await engine.remove() }
            engine = nil
            status = nil
            endBackground()
            do {
                try FileManager.default.removeItem(at: folder)
                UserDefaults.standard.removeObject(forKey: "downloadID")
                self.folder = nil
                source = Data()
                address = ""
                link = ""
                error = ""
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    func protect() {
        guard active, background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "AdraSubs download") { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.active && !self.busy { self.toggle() }
                self.endBackground()
            }
        }
    }

    func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}

struct DownloadView: View {
    @ObservedObject var downloads: Downloads
    @ObservedObject var model: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    let open: (LibraryVideo) -> Void
    @State private var importing = false
    @State private var deleting = false
    @State private var selected: LibraryVideo?
    @State private var replacing: LibraryVideo?

    var body: some View {
        NavigationStack {
            Form {
                if !downloads.videos.isEmpty {
                    Section(ui("Videolarım", "My videos") + " · " + downloads.storage) {
                        ForEach(downloads.videos) { video in
                            HStack {
                                Button {
                                    if model.libraryVideo == nil && model.hasChanges &&
                                        FileManager.default.fileExists(atPath: video.project.path) {
                                        replacing = video
                                    } else { open(video); dismiss() }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(video.url.lastPathComponent).lineLimit(2).truncationMode(.middle)
                                        Text(ByteCountFormatter.string(fromByteCount: video.bytes, countStyle: .file))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }
                                Button(role: .destructive) { selected = video } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }.accessibilityLabel(ui("Sil"))
                            }.buttonStyle(.borderless)
                        }
                    }
                }
                Section("Torrent") {
                    if downloads.folder != nil {
                        if let status = downloads.status {
                            Text(status.name.isEmpty ? ui("Bağlanıyor", "Connecting") : status.name)
                            ProgressView(value: status.percent, total: 100)
                            HStack {
                                Text(String(format: "%.1f%%", status.percent))
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: status.bytesPerSecond),
                                                               countStyle: .file) + "/s")
                            }.monospacedDigit()
                            if !status.error.isEmpty { Text(status.error).foregroundStyle(.red) }
                        }
                        if downloads.status?.state != "finished" {
                            Button(downloads.active ? ui("Duraklat") : ui("Devam et", "Resume")) { downloads.toggle() }
                                .disabled(downloads.busy || downloads.status?.state == "initializing")
                        }
                        Button(ui("Sil"), role: .destructive) { deleting = true }.disabled(downloads.busy)
                    } else {
                        TextField("magnet:?… / https://…", text: $downloads.link, axis: .vertical)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button(ui("Yapıştır")) { downloads.link = UIPasteboard.general.string ?? "" }
                        Button(ui("İndir", "Download")) { downloads.start() }.disabled(downloads.link.isEmpty)
                        Button(ui("Torrent dosyası aç", "Open torrent file")) { importing = true }
                    }
                }
                if !downloads.error.isEmpty { Text(downloads.error).foregroundStyle(.red) }
            }
            .navigationTitle(ui("Video arşivi", "Video library"))
            .alert(ui("Video ve taslağı silinsin mi?", "Delete video and draft?"),
                   isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { video in
                Button(ui("Sil"), role: .destructive) {
                    if model.libraryVideo?.id == video.id { model.closeVideo() }
                    downloads.delete(video)
                }
                Button(ui("İptal"), role: .cancel) {}
            } message: { Text($0.url.lastPathComponent) }
            .alert(ui("Kaydedilmemiş değişiklikler silinsin mi?", "Discard unsaved changes?"),
                   isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), presenting: replacing) { video in
                Button(ui("Aç", "Open"), role: .destructive) { open(video); dismiss() }
                Button(ui("İptal"), role: .cancel) {}
            }
            .toolbar { Button(ui("Kapat")) { dismiss() } }
            .confirmationDialog(ui("İndirme ve dosyalar silinsin mi?", "Delete download and files?"),
                                isPresented: $deleting, titleVisibility: .visible) {
                Button(ui("Sil"), role: .destructive) {
                    if let folder = downloads.folder, model.videoURL?.path.hasPrefix(folder.path + "/") == true {
                        model.closeVideo()
                    }
                    downloads.remove()
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data]) {
                if case let .success(url) = $0 { downloads.start(file: url) }
            }
        }
    }
}
