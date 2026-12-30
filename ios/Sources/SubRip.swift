import Foundation

enum SubRip {
    static func parse(_ content: String, template: String) throws -> String {
        let text = content.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        var cues: [String] = []
        let rows = text.components(separatedBy: "\n")
        var index = 0
        while index < rows.count {
            let row = rows[index].trimmingCharacters(in: .whitespaces)
            index += 1
            if row.isEmpty || Int(row) != nil { continue }
            let times = row.components(separatedBy: "-->")
            guard times.count == 2, let start = milliseconds(times[0]), let end = milliseconds(times[1]),
                  end > start else { throw CocoaError(.fileReadCorruptFile) }
            var body: [String] = []
            while index < rows.count, !rows[index].trimmingCharacters(in: .whitespaces).isEmpty {
                body.append(rows[index])
                index += 1
            }
            guard !body.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            let value = formatting(body.joined(separator: "\\N"))
            let begin = SubtitleLine.timestamp(start)
            let finish = SubtitleLine.timestamp(max(start / 10 * 10 + 10, (end + 5) / 10 * 10))
            cues.append("Dialogue: 0,\(begin),\(finish),Default,,0,0,0,,\(value)")
        }
        guard !cues.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return template + cues.joined(separator: "\n") + "\n"
    }

    static func formatting(_ text: String) -> String {
        var value = text
        for tag in ["b", "i", "u", "s"] {
            value = value.replacingOccurrences(of: "<\(tag)>", with: "{\\\(tag)1}", options: .caseInsensitive)
                .replacingOccurrences(of: "</\(tag)>", with: "{\\\(tag)0}", options: .caseInsensitive)
        }
        return value
    }

    private static func milliseconds(_ input: String) -> Int64? {
        let token = input.split(whereSeparator: \.isWhitespace).first ?? ""
        let components = token.replacingOccurrences(of: ".", with: ",").components(separatedBy: ",")
        guard components.count == 2, components[1].count == 3, let fraction = Int64(components[1]),
              fraction >= 0, let whole = SubtitleLine.milliseconds(components[0] + ".00") else { return nil }
        return whole + fraction
    }

    static func export(_ document: SubtitleDocument) -> String {
        var cues: [String] = []
        let lines = document.lines.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        for line in lines where line.end > line.start {
            var text = ""
            var active: [String] = []
            for (block, isTag) in ASSOverrides.blocks(line.text) {
                if !isTag { text += block; continue }
                for token in ASSOverrides.tokens(block) {
                    if token.hasPrefix("\\r") {
                        for tag in active.reversed() { text += "</\(tag)>" }
                        active.removeAll()
                    }
                    for tag in ["b", "i", "u", "s"] {
                        if token == "\\\(tag)1" && !active.contains(tag) {
                            active.append(tag)
                            text += "<\(tag)>"
                        } else if token == "\\\(tag)0", let index = active.firstIndex(of: tag) {
                            let nested = active.dropFirst(index + 1)
                            for name in active[index...].reversed() { text += "</\(name)>" }
                            for name in nested { text += "<\(name)>" }
                            active.remove(at: index)
                        }
                    }
                }
            }
            for tag in active.reversed() { text += "</\(tag)>" }
            text = text.replacingOccurrences(of: "\\N", with: "\r\n")
                .replacingOccurrences(of: "\\n", with: "\r\n")
                .replacingOccurrences(of: "\\h", with: " ")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            cues.append("\(cues.count + 1)\r\n\(timestamp(line.start)) --> \(timestamp(line.end))\r\n\(text)")
        }
        return cues.joined(separator: "\r\n\r\n") + "\r\n"
    }

    private static func timestamp(_ value: Int64) -> String {
        String(format: "%02lld:%02lld:%02lld,%03lld", value / 3600000,
               value / 60000 % 60, value / 1000 % 60, value % 1000)
    }
}
