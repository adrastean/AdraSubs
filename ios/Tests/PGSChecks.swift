import Foundation
import ImageIO

@main
struct PGSChecks {
    static func main() async throws {
        let file = URL(fileURLWithPath: "ios/Tests/pgs.mkv")
        let cues = try await SubtitleOCR.scanPGS(file, stream: 1, language: "en") { _ in }
        precondition(cues.map(\.text) == ["HELLO WORLD", "SECOND LINE"], "\(cues)")
        precondition(cues.map(\.start) == [210, 1420] && cues.map(\.end) == [690, 2630], "\(cues)")
        let rows = cues.map(\.row).joined(separator: "\n")
        precondition(rows.contains("0:00:00.21,0:00:00.69") && rows.contains("0:00:01.42,0:00:02.63"))
        precondition(cues.allSatisfy { $0.originals.isEmpty })
        var review = try await SubtitleOCR.scanPGS(file, stream: 2, language: "en-US") { _ in }
        precondition(review.count == 1 && review[0].text == "[?]" && review[0].originals.count == 1)
        let source = CGImageSourceCreateWithData(review[0].originals[0] as CFData, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        precondition(image.width == 760 && image.height == 140)
        review[0].text = "Düzeltildi"
        precondition(review[0].row.contains("0:00:02.70,0:00:02.95") && review[0].row.hasSuffix("Düzeltildi"))
    }
}
