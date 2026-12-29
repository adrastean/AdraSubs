import AVFoundation
import Vision

enum SubtitleOCR {
    enum Area: String, CaseIterable {
        case bottom = "Alt", top = "Üst", full = "Tümü"

        var rect: CGRect {
            switch self {
            case .bottom: return CGRect(x: 0, y: 0, width: 1, height: 0.4)
            case .top: return CGRect(x: 0, y: 0.6, width: 1, height: 0.4)
            case .full: return CGRect(x: 0, y: 0, width: 1, height: 1)
            }
        }
    }

    struct Cue {
        let start: Int64
        var end: Int64
        var text: String
        var originals: [Data] = []

        var row: String {
            let safe = text.replacingOccurrences(of: "{", with: "\\{")
                .replacingOccurrences(of: "}", with: "\\}").replacingOccurrences(of: "\n", with: "\\N")
            return "Dialogue: 0,\(SubtitleLine.timestamp(start)),\(SubtitleLine.timestamp(end)),Default,,0,0,0,,\(safe)"
        }
    }

    static func languages() -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return (try? request.supportedRecognitionLanguages()) ?? []
    }

    static func recognizer(area: Area, language: String) throws -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.regionOfInterest = area.rect
        request.usesLanguageCorrection = true
        #if os(macOS)
        request.usesCPUOnly = true
        #endif
        let supported = try request.supportedRecognitionLanguages()
        if supported.contains(language) {
            request.recognitionLanguages = [language]
        } else if let match = supported.first(where: { $0.hasPrefix(language + "-") }) {
            request.recognitionLanguages = [match]
        } else {
            request.automaticallyDetectsLanguage = true
        }
        return request
    }

    static func recognize(_ image: CGImage, using request: VNRecognizeTextRequest) throws -> String {
        try autoreleasepool {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            return observations.compactMap { result -> String? in
                guard let candidate = result.topCandidates(1).first, candidate.confidence >= 0.35 else { return nil }
                return candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    static func scan(_ url: URL, area: Area, step: Int64, language: String,
                     progress: @MainActor (Double) -> Void) async throws -> [Cue] {
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0, seconds < 3_600_000, step > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let duration = max(10, Int64((seconds * 100).rounded()) * 10)
        let frames = AVAssetImageGenerator(asset: asset)
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: 1600, height: 1600)
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = frames.requestedTimeToleranceBefore
        defer { frames.cancelAllCGImageGeneration() }
        return try await scanFrames(duration: duration, area: area, step: step, language: language,
                                    progress: progress) { time in
            try await frames.image(at: CMTime(value: time, timescale: 1000)).image
        }
    }

    static func scanFrames(duration: Int64, area: Area, step: Int64, language: String,
                           progress: @MainActor (Double) -> Void,
                           imageAt: (Int64) async throws -> CGImage?) async throws -> [Cue] {
        guard duration > 0, duration < 3_600_000_000, step > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let request = try recognizer(area: area, language: language)
        var cues: [Cue] = []
        var decoded = 0
        for t in stride(from: Int64(0), to: duration, by: Int(step)) {
            try Task.checkCancellation()
            guard let frame = try? await imageAt(t) else { continue }
            decoded += 1
            let text = try recognize(frame, using: request)
            if !text.isEmpty {
                let end = min(duration, t + step)
                if let last = cues.last, last.end == t, last.text.caseInsensitiveCompare(text) == .orderedSame {
                    cues[cues.count - 1].end = end
                } else {
                    cues.append(Cue(start: t, end: end, text: text))
                }
            }
            await progress(Double(min(duration, t + step)) / Double(duration))
        }
        try Task.checkCancellation()
        guard decoded > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return cues
    }
}
