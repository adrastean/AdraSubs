import Foundation
import ffmpegkit

enum MKVSubtitles {
    typealias Track = EmbeddedSubtitles.Track

    static func tracks(_ source: URL) async throws -> [Track] {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        var tracks: [Track] = []
        let ok = mkvTracks(source.path) { index, codec, language, title in
            let name = String(cString: codec)
            let parts = [String(tracks.count + 1), String(cString: language).uppercased(),
                         String(cString: title), name.uppercased()]
            tracks.append(Track(id: index, title: parts.filter { !$0.isEmpty }.joined(separator: " · "), codec: name))
        }
        guard ok else { throw CocoaError(.fileReadCorruptFile) }
        return tracks
    }

    static func extract(_ source: URL, track: Track, template: String) async throws -> String {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let ass = track.codec == "ass" || track.codec == "ssa"
        guard !track.bitmap else { throw CocoaError(.fileReadUnsupportedScheme) }
        if !ass && !["subrip", "text", "webvtt"].contains(track.codec ?? "") {
            return try convertOtherTrack(source, id: track.id)
        }
        var header = template.replacingOccurrences(of: "\r\n", with: "\n")
        if !header.hasSuffix("\n") { header += "\n" }
        var rows: [String] = []
        let ok = mkvText(source.path, track.id, { _, _, bytes, size in
            if ass {
                let raw = String(decoding: UnsafeBufferPointer(start: bytes, count: Int(size)), as: UTF8.self)
                let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0\u{FEFF}"))
                let prefix = normalized.components(separatedBy: "\n").prefix {
                    $0.trimmingCharacters(in: .whitespaces).lowercased() != "[events]"
                }.joined(separator: "\n")
                if !prefix.isEmpty {
                    header = prefix + "\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
                }
            }
            return !Task.isCancelled
        }, { start, duration, bytes, size in
            guard !Task.isCancelled else { return false }
            guard start >= -3_600_000_000, start < 3_600_000_000, duration < 3_600_000_000 else { return true }
            let end = start + (duration > 0 ? duration : 2000)
            guard end > 0, end < 3_599_999_995 else { return true }
            let first = max(0, (start + 5) / 10 * 10)
            let last = max(first + 10, (end + 5) / 10 * 10)
            let times = SubtitleLine.timestamp(first) + "," + SubtitleLine.timestamp(last)
            let text = String(decoding: UnsafeBufferPointer(start: bytes, count: Int(size)), as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
                .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\n", with: "\\N")
            guard !text.isEmpty else { return true }
            if ass {
                // Matroska stores ReadOrder and Layer before the seven remaining ASS fields.
                let fields = text.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false)
                guard fields.count == 9 else { return true }
                rows.append("Dialogue: \(fields[1]),\(times)," + fields.dropFirst(2).joined(separator: ","))
            } else {
                let body = SubRip.formatting(text)
                rows.append("Dialogue: 0,\(times),Default,,0,0,0,,\(body)")
            }
            return true
        })
        try Task.checkCancellation()
        guard ok, !rows.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return header + rows.joined(separator: "\n") + "\n"
    }

    private static func convertOtherTrack(_ source: URL, id: Int32) throws -> String {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ass")
        defer { try? FileManager.default.removeItem(at: output) }
        let args = ["-nostdin", "-n", "-protocol_whitelist", "file", "-i", source.path,
                    "-map", "0:\(id)", "-c:s", "ass", output.path]
        let session = FFmpegKit.execute(withArguments: args)
        try Task.checkCancellation()
        guard ReturnCode.isSuccess(session?.getReturnCode()) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let script = try String(contentsOf: output, encoding: .utf8)
        guard !SubtitleDocument(script).lines.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return script
    }
}
