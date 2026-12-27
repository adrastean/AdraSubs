import Foundation

struct ASSColor: Equatable {
    // ASS stores inverted alpha, blue, green, red.
    let value: UInt32

    init?(_ code: String) {
        var digits = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let ass = digits.hasPrefix("&H")
        if ass {
            digits.removeFirst(2)
            if digits.last == "&" { digits.removeLast() }
        } else if digits.first == "#" { digits.removeFirst() }
        guard [6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit),
              let number = UInt32(digits, radix: 16) else { return nil }
        if ass {
            value = number
        } else {
            let rgba = digits.count == 6 ? (number << 8) | 255 : number
            value = rgba.byteSwapped ^ 0xFF000000
        }
    }

    var ass: String { String(format: "&H%08X", value) }
    var hex: String {
        let rgba = (value ^ 0xFF000000).byteSwapped
        return rgba & 255 == 255 ? String(format: "#%06X", rgba >> 8) : String(format: "#%08X", rgba)
    }

    func applying(to text: String) -> String {
        let tag = String(format: "\\c&H%06X&\\1a&H%02X&", value & 0xFFFFFF, value >> 24)
        var output = ""
        for (block, isTag) in ASSOverrides.blocks(text) {
            if !isTag { output += block; continue }
            let kept = ASSOverrides.tokens(block).filter { token in
                !["\\c", "\\1c", "\\1a"].contains { name in
                    token == name || token.hasPrefix(name + "&H")
                }
            }.joined()
            if !kept.isEmpty { output += "{" + kept + "}" }
        }
        return ASSOverrides.setting(tag, replacing: [], in: output)
    }
}
