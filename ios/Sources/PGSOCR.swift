import Foundation
import CoreGraphics
import ImageIO

extension SubtitleOCR {
    private static func preview(_ pixels: UnsafePointer<UInt32>, width: Int, height: Int) -> Data? {
        let data = Data(bytes: pixels, count: width * height * 4)
        let png = NSMutableData()
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.first.rawValue
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: flags), provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? png as Data : nil
    }

    static func scanPGS(_ url: URL, stream: Int32, language: String,
                        progress: @escaping @MainActor (Double) -> Void) async throws -> [Cue] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let request = try recognizer(area: .full, language: language)
        var cues: [Cue] = []
        var pending: Cue?
        var lastProgress = -1

        // A PGS display remains visible until the next composition, including a clear.
        func finish(at time: Int64) {
            guard var cue = pending else { return }
            pending = nil
            cue.end = min(cue.end, time)
            if cue.end > cue.start { cues.append(cue) }
        }

        let success = readPGS(url.path, stream) { start, duration, total, pixels, width, height, original in
            guard !Task.isCancelled, start >= -3_600_000_000, start < 3_600_000_000 else { return false }
            let time = max(0, (start + 5) / 10 * 10)
            if total > 0 {
                let percent = min(100, Int(time * 100 / total))
                if percent > lastProgress {
                    lastProgress = percent
                    Task { @MainActor in progress(Double(percent) / 100) }
                }
            }
            guard let pixels else { finish(at: time); return true }
            let w = Int(width), h = Int(height)
            let data = Data(bytes: pixels, count: w * h)
            guard let provider = CGDataProvider(data: data as CFData),
                  let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: [], provider: provider, decode: nil,
                                      shouldInterpolate: false, intent: .defaultIntent),
                  let text = try? recognize(image, using: request) else { return false }
            let line = text.isEmpty ? "[?]" : text
            if let cue = pending, cue.start == time {
                pending?.text += "\n" + line
            } else {
                finish(at: time)
                let end = duration > 0 && duration < 3_600_000_000
                    ? max(time + 10, (start + duration + 5) / 10 * 10) : Int64.max
                pending = Cue(start: time, end: end, text: line)
            }
            if line.contains("[?]"), let original {
                guard let png = preview(original, width: w, height: h) else { return false }
                pending?.originals.append(png)
            }
            return true
        }
        try Task.checkCancellation()
        guard success else { throw CocoaError(.fileReadCorruptFile) }
        if let cue = pending { finish(at: cue.end == Int64.max ? cue.start + 2000 : cue.end) }
        return cues
    }
}
