import AVFoundation
import ffmpegkit

enum MKVConverter {
    static func tracks(_ source: URL) async throws -> [EmbeddedSubtitles.Track] {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let args = ["-v", "error", "-protocol_whitelist", "file", "-select_streams", "s",
                    "-show_entries", "stream=index,codec_name:stream_tags=language,title", "-of", "json", source.path]
        let probe = FFprobeKit.execute(withArguments: args)
        guard ReturnCode.isSuccess(probe?.getReturnCode()), let json = probe?.getAllLogsAsString() else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try EmbeddedSubtitles.parseMKV(Data(json.utf8))
    }

    static func extract(_ source: URL, track: EmbeddedSubtitles.Track) async throws -> String {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ass")
        defer { try? FileManager.default.removeItem(at: output) }
        let args = ["-nostdin", "-n", "-protocol_whitelist", "file", "-i", source.path,
                    "-map", "0:\(track.id)", "-c:s", track.codec == "ass" ? "copy" : "ass", output.path]
        let session = FFmpegKit.execute(withArguments: args)
        try Task.checkCancellation()
        guard ReturnCode.isSuccess(session?.getReturnCode()) else { throw CocoaError(.fileReadCorruptFile) }
        let script = try String(contentsOf: output, encoding: .utf8)
        guard !SubtitleDocument(script).lines.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return script
    }

    static func convert(_ source: URL) async throws -> URL {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("AdraSubs-\(UUID().uuidString).mp4")
        var success = false
        defer { if !success { try? FileManager.default.removeItem(at: output) } }
        let input = ["-nostdin", "-y", "-protocol_whitelist", "file", "-i", source.path,
                     "-map", "0:V:0", "-map", "0:a:0?", "-c:a", "aac", "-ac", "2", "-b:a", "160k"]
        for video in [["-c:v", "copy"], ["-c:v", "h264_videotoolbox", "-b:v", "6M", "-pix_fmt", "yuv420p"]] {
            for subtitles in [["-map", "0:s?", "-c:s", "mov_text"], ["-sn"]] {
                try Task.checkCancellation()
                let args = input + video + subtitles + ["-movflags", "+faststart", output.path]
                let session = FFmpegKit.execute(withArguments: args)
                try Task.checkCancellation()
                guard ReturnCode.isSuccess(session?.getReturnCode()) else { continue }
                let asset = AVURLAsset(url: output)
                if (try? await asset.load(.isPlayable)) == true {
                    success = true
                    return output
                }
            }
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    static func cancel() { FFmpegKit.cancel() }
}
