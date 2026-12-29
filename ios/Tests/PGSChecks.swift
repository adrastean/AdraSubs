import Foundation

@main
struct PGSChecks {
    static func main() async throws {
        let file = URL(fileURLWithPath: "ios/Tests/pgs.mkv")
        let cues = try await SubtitleOCR.scanPGS(file, stream: 1, language: "en") { _ in }
        precondition(cues.map(\.text) == ["HELLO WORLD", "SECOND LINE"], "\(cues)")
        precondition(cues.map(\.start) == [210, 1420] && cues.map(\.end) == [690, 2630], "\(cues)")
        let rows = cues.map(\.row).joined(separator: "\n")
        precondition(rows.contains("0:00:00.21,0:00:00.69") && rows.contains("0:00:01.42,0:00:02.63"))
    }
}
