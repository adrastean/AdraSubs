import Foundation

struct LibraryVideo: Identifiable {
    let url: URL
    let project: URL
    let bytes: Int64
    var id: URL { url }
    var folder: URL { project.deletingLastPathComponent() }

    struct Session: Codable {
        let script: String
        let position: Int64
    }

    func read() throws -> Session? {
        guard FileManager.default.fileExists(atPath: project.path) else { return nil }
        return try JSONDecoder().decode(Session.self, from: Data(contentsOf: project))
    }

    func save(script: String, position: Int64) throws {
        try JSONEncoder().encode(Session(script: script, position: position)).write(to: project, options: .atomic)
    }

    static func archive(_ files: [String], in folder: URL) throws {
        let names = files.filter { ["mp4", "mov", "m4v", "mkv"].contains(($0 as NSString).pathExtension.lowercased()) }
        guard !names.isEmpty, entries(names, in: folder).count == names.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try JSONEncoder().encode(names).write(to: folder.appendingPathComponent("completed.json"), options: .atomic)
    }

    private static func entries(_ names: [String], in folder: URL) -> [LibraryVideo] {
        let media = folder.appendingPathComponent("media", isDirectory: true)
        return names.enumerated().compactMap { index, name in
            let url = media.appendingPathComponent(name)
            guard url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/media/"),
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let bytes = info.fileSize else { return nil }
            return LibraryVideo(url: url, project: folder.appendingPathComponent("edit-\(index).json"), bytes: Int64(bytes))
        }
    }

    static func list(in root: URL) -> [LibraryVideo] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.flatMap { folder -> [LibraryVideo] in
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  folder.resolvingSymlinksInPath().deletingLastPathComponent().path == root.resolvingSymlinksInPath().path,
                  let data = try? Data(contentsOf: folder.appendingPathComponent("completed.json")),
                  let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
            return entries(names, in: folder)
        }.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
    }

    func delete() throws {
        let siblings = Self.list(in: folder.deletingLastPathComponent()).filter { $0.folder == folder }
        guard siblings.contains(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        if siblings.count == 1 {
            try FileManager.default.removeItem(at: folder)
        } else {
            try FileManager.default.removeItem(at: url)
            if FileManager.default.fileExists(atPath: project.path) { try FileManager.default.removeItem(at: project) }
        }
    }
}
