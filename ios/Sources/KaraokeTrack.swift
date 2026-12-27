import Foundation

struct KaraokeTrack {
    struct Syllable {
        var text: String
        var duration: Int64
        var effect = "k"
    }

    var parts: [Syllable] = []
    private(set) var leadingText = ""

    init(_ line: SubtitleLine) {
        var pending = ""
        for (block, isTag) in ASSOverrides.blocks(line.text) {
            if !isTag { pending += block; continue }
            for token in ASSOverrides.tokens(block) {
                let effect = ["kf", "ko", "k", "K"].first { token.hasPrefix("\\" + $0) }
                if let effect, let duration = Int64(token.dropFirst(effect.count + 1)),
                   duration >= 0, duration <= 359_999_999 {
                    if parts.isEmpty { leadingText = pending } else { parts[parts.count - 1].text = pending }
                    parts.append(Syllable(text: "", duration: duration, effect: effect))
                    pending = ""
                } else {
                    pending += "{" + token + "}"
                }
            }
        }
        if !parts.isEmpty {
            parts[parts.count - 1].text = pending
            return
        }
        var words: [String] = []
        var word = ""
        for (block, isTag) in ASSOverrides.blocks(line.text) {
            if isTag { word += "{" + block + "}"; continue }
            for letter in block {
                if !letter.isWhitespace, word.last?.isWhitespace == true {
                    words.append(word)
                    word = ""
                }
                word.append(letter)
            }
        }
        if !word.isEmpty { words.append(word) }
        let total = max(0, (line.end - line.start) / 10)
        for index in words.indices {
            let count = Int64(words.count)
            let length = total * Int64(index + 1) / count - total * Int64(index) / count
            parts.append(Syllable(text: words[index], duration: length))
        }
    }

    var text: String {
        leadingText + parts.map { "{\\\($0.effect)\($0.duration)}" + $0.text }.joined()
    }

    var boundaries: [Int64] {
        var times: [Int64] = [0]
        for part in parts { times.append(times.last! + part.duration) }
        return times
    }

    func splitPoints(_ index: Int) -> [String.Index] {
        let text = parts[index].text
        var positions: [String.Index] = []
        var inside = false
        for i in text.indices {
            if text[i] == "{" { inside = true }
            if !inside, !text[i].isWhitespace { positions.append(i) }
            if text[i] == "}" { inside = false }
        }
        return Array(positions.dropFirst())
    }

    mutating func split(_ index: Int, at point: String.Index) {
        let part = parts[index]
        let left = String(part.text[..<point])
        let first = part.duration * Int64(left.count) / Int64(part.text.count)
        parts[index].text = left
        parts[index].duration = first
        parts.insert(Syllable(text: String(part.text[point...]), duration: part.duration - first,
                              effect: part.effect), at: index + 1)
    }

    mutating func join(_ index: Int) {
        guard index + 1 < parts.count else { return }
        let next = parts.remove(at: index + 1)
        parts[index].text += next.text
        parts[index].duration += next.duration
    }

    mutating func moveBoundary(_ index: Int, to value: Int64) {
        let times = boundaries
        guard index > 0, index < parts.count else { return }
        let time = min(times[index + 1], max(times[index - 1], value))
        parts[index - 1].duration = time - times[index - 1]
        parts[index].duration = times[index + 1] - time
    }
}

// Line templates emit ASS override tags before each syllable, keeping the original text.
enum KaraokeTemplate {
    static let presets = [
        #"{\kf$kdur}"#,
        #"{\ko$kdur}"#,
        #"{\kf$kdur\fscx100\fscy100\t($start,$mid,\fscx122\fscy122)\t($mid,$end,\fscx100\fscy100)}"#,
        #"{\kf$kdur\blur0\t($start,$mid,\blur4)\t($mid,$end,\blur0)}"#,
        #"{\kf$kdur\bord2\t($start,$mid,\bord5\3c&HFFAA33&)\t($mid,$end,\bord2)}"#
    ]

    static func render(_ pattern: String, track: KaraokeTrack) -> String? {
        guard pattern.utf8.count <= 2048, pattern.hasPrefix("{"), pattern.hasSuffix("}"),
              !pattern.contains(where: \.isNewline), !pattern.contains("!"),
              ASSOverrides.blocks(pattern).allSatisfy({ $0.1 && !$0.0.contains("{") }),
              !track.parts.isEmpty else { return nil }
        let times = track.boundaries
        var output = track.leadingText
        for (index, part) in track.parts.enumerated() {
            let start = times[index] * 10
            let end = times[index + 1] * 10
            let vars: [String: Int64] = [
                "start": start, "sstart": start, "end": end, "send": end, "mid": (start + end) / 2,
                "dur": end - start, "sdur": end - start, "kdur": part.duration,
                "i": Int64(index + 1), "si": Int64(index + 1), "syls": Int64(track.parts.count)
            ]
            var rest = pattern[...]
            while let marker = rest.firstIndex(of: "$") {
                output += rest[..<marker]
                rest = rest[rest.index(after: marker)...]
                let name = rest.prefix { $0.isLetter }
                guard let value = vars[name.lowercased()] else { return nil }
                output += String(value)
                rest = rest.dropFirst(name.count)
            }
            output += rest
            output += part.text
            guard output.utf8.count <= 256 * 1024 else { return nil }
        }
        return output
    }
}
