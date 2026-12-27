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

    init() {
        guard let id = UserDefaults.standard.string(forKey: "downloadID"), UUID(uuidString: id) != nil else { return }
        let url = root.appendingPathComponent(id)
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
                    if current.state == "finished" { _ = await engine.pause() }
                    return
                }
                try? await Task.sleep(nanoseconds: 750_000_000)
            }
        }
    }

    func toggle() {
        guard !busy else { return }
        guard let engine else { start(); return }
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
    let open: (URL) -> Void
    @State private var importing = false
    @State private var deleting = false

    var body: some View {
        NavigationStack {
            Form {
                if let folder = downloads.folder {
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
                        if status.state == "finished" {
                            let files = status.files.filter { ["mp4", "mov", "m4v", "mkv"].contains(($0 as NSString).pathExtension.lowercased()) }
                            if files.isEmpty { Text(ui("Video bulunamadı.", "No video found.")) }
                            ForEach(files, id: \.self) { file in
                                Button {
                                    open(folder.appendingPathComponent("media").appendingPathComponent(file))
                                    dismiss()
                                } label: { Label(file, systemImage: file.lowercased().hasSuffix(".mkv") ? "arrow.triangle.2.circlepath" : "play.circle") }
                            }
                        }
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
                if !downloads.error.isEmpty { Text(downloads.error).foregroundStyle(.red) }
            }
            .navigationTitle("Torrent")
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
