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
    private(set) var script: String
    private let newline: String
    private var columns = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
    private var insertion: Int?
    private(set) var lines: [SubtitleLine] = []
    private(set) var comments: [Int: String] = [:]
    private(set) var styles: [String] = []
    private var styleColumns = "name,fontname,fontsize,primarycolour,secondarycolour,outlinecolour,backcolour,bold,italic,underline,strikeout,scalex,scaley,spacing,angle,borderstyle,outline,shadow,alignment,marginl,marginr,marginv,encoding".components(separatedBy: ",")
    private var styleRows: [String: Int] = [:]

    init(_ script: String) {
        self.script = script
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
            } else if key == "dialogue" || key == "comment" {
                insertion = index + 1
                let fields = payload.split(separator: ",", maxSplits: columns.count - 1,
                                           omittingEmptySubsequences: false).map(String.init)
                guard fields.count == columns.count else { continue }
                let values = Dictionary(uniqueKeysWithValues: zip(columns, fields))
                guard let start = SubtitleLine.milliseconds(values["start"] ?? ""),
                      let end = SubtitleLine.milliseconds(values["end"] ?? "") else { continue }
                if key == "comment" {
                    comments[index] = fields.last ?? ""
                    continue
                }
                lines.append(SubtitleLine(id: index, start: start, end: end, text: fields.last ?? "",
                                          style: values["style"] ?? "Default",
                                          layer: Int(values["layer"] ?? "") ?? 0, fields: fields))
            }
        }
    }

    func replacingText(id: Int, with text: String) -> SubtitleDocument? {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return nil }
        var updated = self
        updated.lines[index].text = text.replacingOccurrences(of: "\n", with: "\\N")
        updated.source[id] = render(updated.lines[index])
        updated.script = updated.source.joined(separator: newline)
        return updated
    }

    static func fromText(_ input: String, template: String) throws -> String {
        let rows = input.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
        }.filter { !$0.isEmpty }
        guard !rows.isEmpty, rows.count < 1_800_000 else { throw CocoaError(.fileReadCorruptFile) }
        return template + rows.enumerated().map { index, text in
            let start = Int64(index) * 2000
            let body = text.replacingOccurrences(of: "{", with: "\\{").replacingOccurrences(of: "}", with: "\\}")
            return "Dialogue: 0,\(SubtitleLine.timestamp(start)),\(SubtitleLine.timestamp(start + 2000)),Default,,0,0,0,,\(body)"
        }.joined(separator: "\n") + "\n"
    }

    var plainText: String {
        lines.map { line in
            line.text.replacingOccurrences(of: #"(?<!\\)\{[^}]*\}"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\N", with: " ").replacingOccurrences(of: "\\n", with: " ")
                .replacingOccurrences(of: "\\h", with: " ").replacingOccurrences(of: "\\{", with: "{")
                .replacingOccurrences(of: "\\}", with: "}")
        }.joined(separator: "\n")
    }

    func moving(_ selection: Set<Int>, down: Bool) -> String {
        var rows = source
        var occupied = selection
        let indices = down ? Array(lines.indices.reversed()) : Array(lines.indices)
        for i in indices {
            let next = i + (down ? 1 : -1)
            guard lines.indices.contains(next), occupied.contains(lines[i].id),
                  !occupied.contains(lines[next].id) else { continue }
            rows.swapAt(lines[i].id, lines[next].id)
            occupied.remove(lines[i].id)
            occupied.insert(lines[next].id)
        }
        return rows.joined(separator: newline)
    }

    var usedFonts: [String] {
        var usedStyles = Set(lines.map(\.style))
        var names = Set<String>()
        let tags = try! NSRegularExpression(pattern: #"\\(fn|r)([^\\{}]+)"#)
        for line in lines {
            for match in tags.matches(in: line.text, range: NSRange(line.text.startIndex..., in: line.text)) {
                let text = line.text as NSString
                let name = text.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if text.substring(with: match.range(at: 1)) == "fn" { names.insert(name) }
                else { usedStyles.insert(name) }
            }
        }
        for style in usedStyles {
            if let font = (styleFields(style) ?? styleFields("Default"))?["fontname"] { names.insert(font) }
        }
        return names.filter { !$0.isEmpty }.sorted()
    }

    struct ExportOptions {
        var visibleAt: Int64?
        var omitComments = false
        var cleanProject = false
        var fixStyles = false
        var scale = 1.0
    }

    func exported(_ options: ExportOptions) -> String {
        var rows = source
        var omitted = options.omitComments ? Set(comments.keys) : Set<Int>()
        if options.cleanProject {
            var skip = false
            for (index, raw) in source.enumerated() {
                let name = raw.trimmingCharacters(in: .whitespaces).lowercased()
                if name.hasPrefix("[") { skip = name == "[aegisub project garbage]" }
                if skip { omitted.insert(index) }
            }
        }
        let known = Set(styles)
        for var line in lines {
            if let time = options.visibleAt, !(line.start <= time && time < line.end) {
                omitted.insert(line.id)
                continue
            }
            if options.fixStyles && !known.contains(line.style) {
                line.style = known.contains("Default") ? "Default" : styles.first ?? "Default"
            }
            if options.scale != 1 {
                line.start = Int64((Double(line.start) * options.scale / 10).rounded()) * 10
                line.end = max(line.start + 10, Int64((Double(line.end) * options.scale / 10).rounded()) * 10)
                line.text = Self.retimeTags(line.text, scale: options.scale)
            }
            if options.fixStyles || options.scale != 1 { rows[line.id] = render(line) }
        }
        return rows.indices.compactMap { omitted.contains($0) ? nil : rows[$0] }.joined(separator: newline)
    }

    private static let timedTags = try! NSRegularExpression(
        pattern: #"\\(?:[kK][fot]?\s*|move\((?:[^,()]*,){4}|fad\(|fade\((?:[^,()]*,){3}|t\((?=\s*-?\d+\s*,\s*-?\d+\s*,))(-?\d+(?:\s*,\s*-?\d+)*)"#)

    private static func retimeTags(_ text: String, scale: Double) -> String {
        let result = NSMutableString(string: text)
        for match in timedTags.matches(in: text, range: NSRange(location: 0, length: result.length)).reversed() {
            let prefix = (text as NSString).substring(to: match.range.location)
            guard prefix.lastIndex(of: "{").map({ !prefix[$0...].contains("}") }) == true else { continue }
            let range = match.range(at: 1)
            let times = result.substring(with: range).split(separator: ",").map { raw -> String in
                guard let value = Double(raw.trimmingCharacters(in: .whitespaces)), abs(value) <= 4_000_000_000 else {
                    return String(raw)
                }
                return String(Int64((value * scale).rounded()))
            }
            result.replaceCharacters(in: range, with: times.joined(separator: ","))
        }
        return result as String
    }

    func commenting(_ ids: Set<Int>, restore: Bool = false) -> String {
        var rows = source
        let allowed = restore ? Set(comments.keys) : Set(lines.map(\.id))
        for id in ids.intersection(allowed) {
            rows[id] = (restore ? "Dialogue" : "Comment") + rows[id].drop(while: { $0 != ":" })
        }
        return rows.joined(separator: newline)
    }

    func sortedLines(by key: String, selection: Set<Int>) -> String {
        let targets = lines.filter { selection.isEmpty || selection.contains($0.id) }
        let sorted = targets.sorted { a, b in
            switch key {
            case "start": return a.start < b.start
            case "end": return a.end < b.end
            case "layer": return a.layer < b.layer
            default:
                return (field(key, in: a) ?? "").localizedStandardCompare(field(key, in: b) ?? "") == .orderedAscending
            }
        }
        var rows = source
        for (target, line) in zip(targets, sorted) { rows[target.id] = source[line.id] }
        return rows.joined(separator: newline)
    }

    var overlappingLines: Set<Int> {
        var ids: Set<Int> = []
        var longest: SubtitleLine?
        for line in lines.sorted(by: { $0.start < $1.start }) where line.end > line.start {
            if let prior = longest, line.start < prior.end {
                ids.insert(prior.id)
                ids.insert(line.id)
            }
            if line.end > (longest?.end ?? 0) { longest = line }
        }
        return ids
    }

    private var infoRange: Range<Int>? {
        let trim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}"))
        guard let start = source.firstIndex(where: {
            $0.trimmingCharacters(in: trim).lowercased() == "[script info]"
        }) else { return nil }
        let end = source[(start + 1)...].firstIndex { $0.trimmingCharacters(in: trim).hasPrefix("[") }
        return (start + 1)..<(end ?? source.count)
    }

    func info(_ key: String) -> String? {
        guard let range = infoRange else { return nil }
        for row in source[range] {
            let pair = row.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2 && pair[0].trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(key) == .orderedSame {
                return pair[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    func updatingInfo(_ changes: [String: String]) -> String {
        var rows = source
        let range = infoRange ?? (0..<0)
        var additions: [String] = []
        if infoRange == nil { additions.append("[Script Info]") }
        for key in changes.keys.sorted() {
            guard let value = changes[key], !value.contains(where: \.isNewline) else { continue }
            let updated = key + ": " + value
            if let index = range.first(where: {
                source[$0].trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(key.lowercased() + ":")
            }) {
                rows[index] = updated
            } else { additions.append(updated) }
        }
        rows.insert(contentsOf: additions, at: range.lowerBound)
        return rows.joined(separator: newline)
    }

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

    enum JoinMode { case concatenate, keepFirst, karaoke }

    func joined(_ selection: Set<Int>, mode: JoinMode) -> String {
        let chosen = lines.filter { selection.contains($0.id) }
        guard chosen.count >= 2, var first = chosen.first else { return script }
        first.start = chosen.map(\.start).min() ?? first.start
        first.end = chosen.map(\.end).max() ?? first.end
        switch mode {
        case .keepFirst: break
        case .concatenate: first.text = chosen.map(\.text).joined(separator: "\\N")
        case .karaoke:
            let ordered = chosen.sorted { $0.start < $1.start }
            first.text = ordered.indices.map { index in
                let end = index + 1 < ordered.count ? ordered[index + 1].start : first.end
                return "{\\k\((end - ordered[index].start) / 10)}" + ordered[index].text
            }.joined()
        }
        return editing(selection) { $0.id == first.id ? [first] : [] }
    }

    func continuous(_ selection: Set<Int>, adjustStarts: Bool) -> String? {
        var chosen = lines.filter { selection.contains($0.id) }
        guard chosen.count > 1 else { return nil }
        for index in 1..<chosen.count {
            if adjustStarts { chosen[index].start = chosen[index - 1].end }
            else { chosen[index - 1].end = chosen[index].start }
        }
        guard chosen.allSatisfy(\.isValid) else { return nil }
        var rows = source
        for line in chosen { rows[line.id] = render(line) }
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
