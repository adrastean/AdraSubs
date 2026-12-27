import Foundation

enum ASSOverrides {
    // UITextChecker returns UTF-16 offsets. Mask markup without shifting the original text.
    static func spellText(_ text: String) -> String {
        blocks(text).map { part, tag in
            if tag { return String(repeating: " ", count: part.utf16.count + 2) }
            return part.replacingOccurrences(of: "\\N", with: "  ")
                .replacingOccurrences(of: "\\n", with: "  ").replacingOccurrences(of: "\\h", with: "  ")
        }.joined()
    }

    // Split only at top-level tags. Animated tags inside \t(...) belong to the transform.
    static func tokens(_ block: String) -> [String] {
        var parts: [String] = []
        var depth = 0
        var current = ""
        for character in block {
            if character == "\\" && depth == 0 && !current.isEmpty {
                parts.append(current)
                current = ""
            }
            if character == "(" { depth += 1 }
            if character == ")" { depth = max(0, depth - 1) }
            current.append(character)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    static func blocks(_ text: String) -> [(String, Bool)] {
        var result: [(String, Bool)] = []
        var rest = text[...]
        while let start = rest.firstIndex(of: "{"), let end = rest[start...].firstIndex(of: "}") {
            if start != rest.startIndex { result.append((String(rest[..<start]), false)) }
            result.append((String(rest[rest.index(after: start)..<end]), true))
            rest = rest[rest.index(after: end)...]
        }
        if !rest.isEmpty { result.append((String(rest), false)) }
        return result
    }

    static func value(_ name: String, in text: String) -> String? {
        for (block, isTag) in blocks(text) where isTag {
            for token in tokens(block) where token.hasPrefix("\\" + name) {
                let value = token.dropFirst(name.count + 1)
                if value.first == "(", value.last == ")" { return String(value.dropFirst().dropLast()) }
                if Double(value) != nil { return String(value) }
            }
        }
        return nil
    }

    static func setting(_ tag: String, replacing names: [String], in text: String) -> String {
        var output = ""
        for (part, isTag) in blocks(text) {
            if !isTag { output += part; continue }
            let kept = tokens(part).filter { token in
                !names.contains { name in
                    guard token.hasPrefix("\\" + name) else { return false }
                    let suffix = token.dropFirst(name.count + 1)
                    return suffix.first == "(" || Double(suffix) != nil
                }
            }.joined()
            if !kept.isEmpty { output += "{" + kept + "}" }
        }
        if tag.isEmpty { return output }
        if output.hasPrefix("{") { return "{" + tag + output.dropFirst() }
        return "{" + tag + "}" + output
    }
}

extension SubtitleDocument {
    enum FormatState { case off, on, mixed }

    func formatState(_ tag: String, line: SubtitleLine) -> FormatState {
        let key = ["b": "bold", "i": "italic", "u": "underline", "s": "strikeout"][tag] ?? ""
        func inherited(_ style: String) -> Bool {
            (Int(styleFields(style)?[key] ?? "") ?? 0) != 0
        }
        var base = inherited(line.style)
        var enabled = base
        var first: Bool?
        for (part, isTag) in ASSOverrides.blocks(line.text) {
            if !isTag {
                if let first, first != enabled { return .mixed }
                first = enabled
                continue
            }
            for token in ASSOverrides.tokens(part) {
                if token.hasPrefix("\\r") {
                    base = inherited(token.count == 2 ? line.style : String(token.dropFirst(2)))
                    enabled = base
                } else if token == "\\" + tag {
                    enabled = base
                } else if token.hasPrefix("\\" + tag), let value = Int(token.dropFirst(2)) {
                    enabled = tag == "b" ? value == 1 || value == -1 || value >= 600 : value != 0
                }
            }
        }
        return (first ?? enabled) ? .on : .off
    }

    func toggling(_ tag: String, line: SubtitleLine) -> String {
        let prefix = "\\" + tag
        let command = prefix + (formatState(tag, line: line) == .on ? "0" : "1")
        var result = ""
        for (part, isTag) in ASSOverrides.blocks(line.text) {
            if !isTag { result += part; continue }
            var kept = ""
            for token in ASSOverrides.tokens(part) {
                if token == prefix || (token.hasPrefix(prefix) && Int(token.dropFirst(2)) != nil) { continue }
                kept += token
                if token.hasPrefix("\\r") { kept += command }
            }
            if !kept.isEmpty { result += "{" + kept + "}" }
        }
        return ASSOverrides.setting(command, replacing: [], in: result)
    }

    var resolution: CGSize {
        var width = 0
        var height = 0
        for row in script.components(separatedBy: .newlines) {
            let fields = row.components(separatedBy: ":")
            guard fields.count == 2, let value = Int(fields[1].trimmingCharacters(in: .whitespaces)),
                  value > 0, value <= 100000 else { continue }
            switch fields[0].lowercased() {
            case "playresx": width = value
            case "playresy": height = value
            default: continue
            }
        }
        if width == 0 && height == 0 { return CGSize(width: 384, height: 288) }
        if width == 0 { width = height == 1024 ? 1280 : height * 4 / 3 }
        if height == 0 { height = width == 1280 ? 1024 : width * 3 / 4 }
        return CGSize(width: CGFloat(max(1, width)), height: CGFloat(max(1, height)))
    }

    func anchor(for line: SubtitleLine) -> CGPoint {
        let size = resolution
        let style = styleFields(line.style) ?? [:]
        let align = Int(ASSOverrides.value("an", in: line.text) ?? style["alignment"] ?? "2") ?? 2
        func margin(_ name: String) -> CGFloat {
            let value = Int(field(name, in: line) ?? "") ?? 0
            return CGFloat(value > 0 ? value : Int(style[name] ?? "") ?? 0)
        }
        let x = [margin("marginl"), size.width / 2, size.width - margin("marginr")]
        let y = [size.height - margin("marginv"), size.height / 2, margin("marginv")]
        let index = max(1, min(9, align)) - 1
        return CGPoint(x: x[index % 3], y: y[index / 3])
    }
}
