import Foundation

struct TimingProcessor {
    static func frameNumbers(_ text: String, count: Int) throws -> [Int] {
        let rows = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard rows.count > 2, rows[0] == "# keyframe format v1", rows[1].hasPrefix("fps ") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var result = Set<Int>()
        for row in rows.dropFirst(2) where !row.isEmpty {
            guard let index = Int(row), (0..<count).contains(index) else { throw CocoaError(.fileReadCorruptFile) }
            result.insert(index)
        }
        guard !result.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return result.sorted()
    }

    var leadIn: Int64 = 0
    var leadOut: Int64 = 0
    var gap: Int64 = 0
    var overlap: Int64 = 0
    var bias: Int64 = 50
    var startBefore: Int64 = 0
    var startAfter: Int64 = 0
    var endBefore: Int64 = 0
    var endAfter: Int64 = 0
    var keyframes: [Int64] = []

    func process(_ document: SubtitleDocument, selection: Set<Int>, styles: Set<String>) -> String {
        var lines = document.lines.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let eligible = Set(lines.filter {
            (selection.isEmpty || selection.contains($0.id)) && styles.contains($0.style) && $0.isValid
        }.map(\.id))
        let starts = lines.map(\.start).sorted()
        let ends = lines.map(\.end).sorted()
        var previousEnd: Int64 = 0
        for i in lines.indices {
            let start = lines[i].start, end = lines[i].end
            guard eligible.contains(lines[i].id) else {
                previousEnd = max(previousEnd, end)
                continue
            }
            let previousIndex = lowerBound(ends, start + 1) - 1
            let previous = max(previousIndex >= 0 ? ends[previousIndex] : 0, min(previousEnd, start))
            let nextIndex = lowerBound(starts, end)
            let next = nextIndex < starts.count ? starts[nextIndex] : 3_599_999_990
            lines[i].start = max(previous, start - leadIn)
            lines[i].end = min(next, end + leadOut)
            previousEnd = max(previousEnd, lines[i].end)
        }
        if lines.count > 1 {
            for i in 1..<lines.count where eligible.contains(lines[i - 1].id) && eligible.contains(lines[i].id) {
                let previous = lines[i - 1], next = lines[i]
                let delta = next.start - previous.end
                guard delta != 0, delta <= gap, delta >= -overlap, previous.end < next.end else { continue }
                let meeting = (previous.end + delta * bias / 100 + 5) / 10 * 10
                guard meeting > previous.start, meeting < next.end else { continue }
                lines[i - 1].end = meeting
                lines[i].start = meeting
            }
        }
        for i in lines.indices where eligible.contains(lines[i].id) {
            let start = snap(lines[i].start, before: startBefore, after: startAfter)
            let end = snap(lines[i].end, before: endBefore, after: endAfter)
            if start < end {
                lines[i].start = start
                lines[i].end = end
            }
        }
        let updates = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) })
        let changed = Set(document.lines.filter { updates[$0.id] != $0 }.map(\.id))
        return document.editing(changed) { [updates[$0.id]!] }
    }

    private func lowerBound(_ sorted: [Int64], _ value: Int64) -> Int {
        var low = 0, high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < value { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func snap(_ time: Int64, before: Int64, after: Int64) -> Int64 {
        guard before > 0 || after > 0 else { return time }
        let index = lowerBound(keyframes, time)
        let match = [index - 1, index].filter { keyframes.indices.contains($0) }.map { keyframes[$0] }
            .filter { $0 - time <= before && time - $0 <= after }
            .min(by: { abs($0 - time) < abs($1 - time) })
        return match.map { ($0 + 5) / 10 * 10 } ?? time
    }
}
