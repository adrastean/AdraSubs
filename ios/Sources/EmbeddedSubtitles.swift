import AVFoundation

enum EmbeddedSubtitles {
    struct Track: Identifiable {
        let id: CMPersistentTrackID
        let title: String
        var codec: String? = nil
        var pgs: Bool { codec == "hdmv_pgs_subtitle" }
        var bitmap: Bool {
            ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub"].contains(codec ?? "")
        }
    }

    static func parseMKV(_ data: Data) throws -> [Track] {
        struct Stream: Decodable {
            let index: Int32
            let codec_name: String?
            let tags: [String: String]?
        }
        struct Probe: Decodable { let streams: [Stream] }
        return try JSONDecoder().decode(Probe.self, from: data).streams.enumerated().map { offset, stream in
            let codec = stream.codec_name ?? "unknown"
            let language = stream.tags?["language"] ?? "und"
            let title = stream.tags?["title"] ?? ""
            let parts = [String(offset + 1), language.uppercased(), title, codec.uppercased()]
            return Track(id: stream.index, title: parts.filter { !$0.isEmpty }.joined(separator: " · "), codec: codec)
        }
    }

    static func tracks(_ url: URL) async throws -> [Track] {
        let asset = AVURLAsset(url: url)
        var choices: [Track] = []
        for track in try await asset.load(.tracks) where track.mediaType == .subtitle || track.mediaType == .text {
            let formats = try await track.load(.formatDescriptions)
            guard let format = formats.first else { continue }
            let codec = CMFormatDescriptionGetMediaSubType(format)
            guard codec == 0x74783367 || codec == 0x77767474 else { continue } // tx3g / wvtt
            let language = try await track.load(.languageCode) ?? "und"
            let name = Locale(identifier: "tr").localizedString(forLanguageCode: language) ?? language
            choices.append(Track(id: track.trackID, title: "\(choices.count + 1) · \(name)"))
        }
        return choices
    }

    static func extract(_ url: URL, id: CMPersistentTrackID, template: String) async throws -> String {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.load(.tracks).first(where: { $0.trackID == id }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { throw CocoaError(.fileReadUnsupportedScheme) }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        defer { reader.cancelReading() }
        var rows: [String] = []
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let start = sample.presentationTimeStamp.seconds
            let end = start + sample.duration.seconds
            guard start.isFinite, end.isFinite, start >= 0, end > start, end < 3_600_000,
                  let buffer = sample.dataBuffer, let format = sample.formatDescription else { continue }
            let size = CMBlockBufferGetDataLength(buffer)
            guard size > 0, size <= 4_194_304 else { continue }
            var bytes = [UInt8](repeating: 0, count: size)
            guard CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: size, destination: &bytes) == 0,
                  let text = decode(bytes, codec: CMFormatDescriptionGetMediaSubType(format)),
                  !text.isEmpty else { continue }
            let a = Int64((start * 100).rounded()) * 10
            let b = max(a + 10, Int64((end * 100).rounded()) * 10)
            let body = text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\\N")
                .replacingOccurrences(of: "{", with: "\\{").replacingOccurrences(of: "}", with: "\\}")
            rows.append("Dialogue: 0,\(SubtitleLine.timestamp(a)),\(SubtitleLine.timestamp(b)),Default,,0,0,0,,\(body)")
        }
        guard reader.status == .completed, !rows.isEmpty else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        return template + rows.joined(separator: "\n") + "\n"
    }

    static func decode(_ bytes: [UInt8], codec: FourCharCode) -> String? {
        if codec == 0x74783367 {
            guard bytes.count >= 2 else { return nil }
            let length = Int(bytes[0]) * 256 + Int(bytes[1])
            guard length > 0, length <= bytes.count - 2 else { return nil }
            let data = Data(bytes[2..<(length + 2)])
            let utf16 = data.starts(with: [255, 254]) || data.starts(with: [254, 255])
            return String(data: data, encoding: utf16 ? .utf16 : .utf8)
        }
        guard codec == 0x77767474 else { return nil }
        func boxes(_ range: Range<Int>, named type: String) -> [Range<Int>] {
            var offset = range.lowerBound
            var result: [Range<Int>] = []
            while offset + 8 <= range.upperBound {
                let size = bytes[offset..<(offset + 4)].reduce(0) { $0 * 256 + Int($1) }
                guard size >= 8, size <= range.upperBound - offset else { break }
                if bytes[(offset + 4)..<(offset + 8)].elementsEqual(type.utf8) {
                    result.append((offset + 8)..<(offset + size))
                }
                offset += size
            }
            return result
        }
        return boxes(bytes.indices, named: "vttc").flatMap { boxes($0, named: "payl") }
            .compactMap { String(bytes: bytes[$0], encoding: .utf8) }.joined(separator: "\n")
    }
}
