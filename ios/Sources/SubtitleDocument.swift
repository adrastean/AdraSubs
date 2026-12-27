import Foundation

struct SubtitleLine: Identifiable, Equatable {
    let id: Int
    var start: Int64
    var end: Int64
    var text: String
    var style: String
    var layer: Int
    fileprivate var fields: [String]

    static func timestamp(_ ms: Int64) -> String {
        String(format: "%lld:%02lld:%02lld.%02lld", ms / 3600000,
               ms / 60000 % 60, ms / 1000 % 60, ms / 10 % 100)
    }

    static func enteredSeconds(_ input: String) -> Int64? {
        let parts = input.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".").components(separatedBy: ".")
        guard parts.count <= 2, let seconds = Int64(parts[0]), (0..<3_600_000).contains(seconds),
              parts[0].allSatisfy({ $0.isNumber }) else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= 2, fraction.allSatisfy({ $0.isNumber }),
              let hundredths = Int64((fraction + "00").prefix(2)) else { return nil }
        return seconds * 1000 + hundredths * 10
    }

    static func milliseconds(_ value: String) -> Int64? {
        let parts = value.trimmingCharacters(in: .whitespaces).components(separatedBy: ":")
        guard parts.count == 3, let hours = Int64(parts[0]), hours >= 0, hours <= 999,
              let minutes = Int64(parts[1]), minutes >= 0, minutes < 60 else { return nil }
        let seconds = parts[2].components(separatedBy: ".")
        guard seconds.count == 2, let whole = Int64(seconds[0]), whole >= 0, whole < 60,
              seconds[1].count == 2, let fraction = Int64(seconds[1]), fraction >= 0 else { return nil }
        return ((hours * 60 + minutes) * 60 + whole) * 1000 + fraction * 10
    }

    var isValid: Bool {
        start >= 0 && end > start && !style.contains(",") && !style.isEmpty && layer >= 0
    }
}

struct SubtitleDocument {
    private var source: [String]
    private let newline: String
    private var columns = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
    private var insertion: Int?
    private(set) var lines: [SubtitleLine] = []
    private(set) var styles: [String] = []
    private var styleColumns = "name,fontname,fontsize,primarycolour,secondarycolour,outlinecolour,backcolour,bold,italic,underline,strikeout,scalex,scaley,spacing,angle,borderstyle,outline,shadow,alignment,marginl,marginr,marginv,encoding".components(separatedBy: ",")
    private var styleRows: [String: Int] = [:]

    init(_ script: String) {
        newline = script.contains("\r\n") ? "\r\n" : "\n"
        source = script.components(separatedBy: newline)
        var section = ""
        for (index, raw) in source.enumerated() {
            let row = raw.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if row.hasPrefix("[") {
                section = row.lowercased()
                if section == "[events]" { insertion = index + 1 }
                continue
            }
            guard let colon = row.firstIndex(of: ":") else { continue }
            let key = row.prefix(upTo: colon).lowercased()
            let payload = String(raw.drop(while: { $0 != ":" }).dropFirst().drop(while: { $0 == " " }))
            if section == "[v4+ styles]" {
                let parts = payload.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if key == "format" { styleColumns = parts.map { $0.lowercased() } }
                if key == "style", let column = styleColumns.firstIndex(of: "name"), column < parts.count {
                    let name = parts[column]
                    if !styles.contains(name) { styles.append(name) }
                    styleRows[name] = index
                }
            }
            guard section == "[events]" else { continue }
            if key == "format" {
                let names = payload.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                guard names.last == "text", names.count == columns.count, Set(names) == Set(columns),
                      lines.isEmpty else {
                    insertion = nil
                    lines = []
                    return
                }
                columns = names
                insertion = index + 1
            } else if key == "dialogue" {
                insertion = index + 1
                let fields = payload.split(separator: ",", maxSplits: columns.count - 1,
                                           omittingEmptySubsequences: false).map(String.init)
                guard fields.count == columns.count else { continue }
                let values = Dictionary(uniqueKeysWithValues: zip(columns, fields))
                guard let start = SubtitleLine.milliseconds(values["start"] ?? ""),
                      let end = SubtitleLine.milliseconds(values["end"] ?? "") else { continue }
                lines.append(SubtitleLine(id: index, start: start, end: end, text: fields.last ?? "",
                                          style: values["style"] ?? "Default",
                                          layer: Int(values["layer"] ?? "") ?? 0, fields: fields))
            }
        }
    }

    var script: String { source.joined(separator: newline) }

    func field(_ name: String, in line: SubtitleLine) -> String? {
        guard let index = columns.firstIndex(of: name), index < line.fields.count else { return nil }
        return line.fields[index]
    }

    func updateField(_ key: String, value: String, line: inout SubtitleLine) {
        guard let index = columns.firstIndex(of: key), line.fields.indices.contains(index),
              !value.contains(","), !value.contains(where: \.isNewline) else { return }
        line.fields[index] = value
    }

    func matching(_ query: String, field: String, mode: String, caseSensitive: Bool,
                  inverted: Bool) throws -> Set<Int> {
        let options: String.CompareOptions = caseSensitive ? [] : .caseInsensitive
        let regex = mode == "regex" ? try NSRegularExpression(pattern: query,
            options: caseSensitive ? [] : .caseInsensitive) : nil
        return Set(lines.compactMap { line in
            let text = self.field(field, in: line) ?? ""
            let match: Bool
            if let regex {
                match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
            } else if mode == "exact" {
                match = text.compare(query, options: options, locale: .current) == .orderedSame
            } else {
                match = text.range(of: query, options: options, locale: .current) != nil
            }
            return match != inverted ? line.id : nil
        })
    }

    func copiedRows(_ selection: Set<Int>) -> String {
        let standard = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        return lines.filter { selection.contains($0.id) }.map { line in
            "Dialogue: " + standard.map { field($0, in: line) ?? "" }.joined(separator: ",")
        }.joined(separator: "\n")
    }

    func pasteOver(_ selection: Set<Int>, input: String, keys: Set<String>) -> String? {
        let target = lines.filter { selection.contains($0.id) }
        let incoming = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
            .filter { !$0.isEmpty }
        guard !target.isEmpty, !keys.isEmpty, !incoming.isEmpty else { return nil }
        let standard = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var rows = source
        for (line, raw) in zip(target, incoming) {
            var fields = line.fields
            if raw.lowercased().hasPrefix("dialogue:") {
                let data = raw.dropFirst(9).drop(while: { $0 == " " })
                let parts = data.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
                guard parts.count == 10 else { return nil }
                for (key, part) in zip(standard, parts) where keys.contains(key) {
                    guard let index = columns.firstIndex(of: key) else { return nil }
                    fields[index] = String(part)
                }
            } else {
                guard keys == ["text"] else { return nil }
                fields[fields.count - 1] = raw
            }
            let values = Dictionary(uniqueKeysWithValues: zip(columns, fields))
            guard let begin = SubtitleLine.milliseconds(values["start"] ?? ""),
                  let finish = SubtitleLine.milliseconds(values["end"] ?? ""), finish > begin,
                  let layer = Int32(values["layer"] ?? ""), layer >= 0,
                  !(values["style"] ?? "").isEmpty else { return nil }
            rows[line.id] = "Dialogue: " + fields.joined(separator: ",")
        }
        return rows.joined(separator: newline)
    }

    func styleFields(_ name: String) -> [String: String]? {
        guard let index = styleRows[name], Set(styleColumns).count == styleColumns.count else { return nil }
        let parts = source[index].drop(while: { $0 != ":" }).dropFirst().components(separatedBy: ",")
        guard parts.count == styleColumns.count else { return nil }
        return Dictionary(uniqueKeysWithValues: zip(styleColumns, parts.map {
            $0.trimmingCharacters(in: .whitespaces)
        }))
    }

    func styleScript(_ original: String, fields: [String: String], copy: Bool) -> String? {
        guard let index = styleRows[original], let name = fields["name"], !name.isEmpty,
              !name.contains(","), !name.contains(where: \.isNewline),
              !styles.contains(where: { (copy || $0 != original) && $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            return nil
        }
        var rows = source
        let row = "Style: " + styleColumns.map { fields[$0] ?? "" }.joined(separator: ",")
        if copy { rows.insert(row, at: index + 1) } else { rows[index] = row }
        if !copy && original != name {
            for var line in lines where line.style == original {
                line.style = name
                rows[line.id] = render(line)
            }
        }
        return rows.joined(separator: newline)
    }

    func newLine(at time: Int64) -> SubtitleLine? {
        guard let insertion else { return nil }
        let fields = columns.map { ["marginl", "marginr", "marginv"].contains($0) ? "0" : "" }
        return SubtitleLine(id: insertion, start: time, end: time + 2000, text: "",
                            style: styles.first ?? "Default", layer: 0, fields: fields)
    }

    func shifted(by delta: Int64, selection: Set<Int> = []) -> String? {
        var rows = source
        guard let start = columns.firstIndex(of: "start"), let end = columns.firstIndex(of: "end") else {
            return nil
        }
        for line in lines where selection.isEmpty || selection.contains(line.id) {
            guard line.start + delta >= 0, line.end + delta <= 3_599_999_990 else { return nil }
            var fields = line.fields
            fields[start] = SubtitleLine.timestamp(line.start + delta)
            fields[end] = SubtitleLine.timestamp(line.end + delta)
            rows[line.id] = "Dialogue: " + fields.joined(separator: ",")
        }
        return rows.joined(separator: newline)
    }

    func editing(_ selection: Set<Int>, transform: (SubtitleLine) -> [SubtitleLine]) -> String {
        var rows = source
        for line in lines.reversed() where selection.contains(line.id) {
            let replacements = transform(line)
            rows.replaceSubrange(line.id...line.id, with: replacements.map(render))
        }
        return rows.joined(separator: newline)
    }

    private func render(_ item: SubtitleLine) -> String {
        let updates = ["start": SubtitleLine.timestamp(item.start), "end": SubtitleLine.timestamp(item.end),
                       "text": item.text.replacingOccurrences(of: "\n", with: "\\N"),
                       "style": item.style, "layer": String(item.layer)]
        let fields = zip(columns, item.fields).map { updates[$0.0] ?? $0.1 }
        return "Dialogue: " + fields.joined(separator: ",")
    }

    func scriptReplacing(_ line: SubtitleLine, with replacements: [SubtitleLine],
                         alsoRemoving next: SubtitleLine? = nil) -> String {
        var rows = source
        if let next { rows.remove(at: next.id) }
        if line.id != insertion { rows.remove(at: line.id) }
        let rendered = replacements.map(render)
        rows.insert(contentsOf: rendered, at: line.id)
        return rows.joined(separator: newline)
    }
}
