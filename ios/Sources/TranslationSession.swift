import Foundation

struct TranslationSession {
    let lines: [SubtitleLine]
    private(set) var index = 0
    private var parts: [(String, Bool)] = []
    private var block = 0
    private var edits: [Int: [Int: String]] = [:]
    var translation = ""

    init(lines: [SubtitleLine]) {
        self.lines = lines
    }

    var line: SubtitleLine? { parts.isEmpty ? nil : lines[index] }
    var original: String { parts.isEmpty ? "" : parts[block].0 }
    private var firstIndex = 0
    var canGoBack: Bool { index > firstIndex }

    @MainActor
    mutating func start(_ model: PlayerViewModel) -> Bool {
        guard move(1, from: -1, model: model, autoplay: false) else { return false }
        firstIndex = index
        return true
    }

    @MainActor
    mutating func advance(_ model: PlayerViewModel) -> Bool {
        guard let line else { return false }
        storeBlock(line.id)
        if let next = parts.indices.first(where: { $0 > block && !parts[$0].1 }) {
            block = next
            translation = edits[line.id]?[block] ?? ""
            return true
        }
        save(line, model: model)
        return move(1, from: index, model: model, autoplay: true)
    }

    @MainActor
    mutating func previous(_ model: PlayerViewModel) {
        guard let line, canGoBack else { return }
        storeBlock(line.id)
        save(line, model: model)
        _ = move(-1, from: index, model: model, autoplay: false)
    }

    @MainActor
    mutating func skip(_ model: PlayerViewModel) -> Bool {
        move(1, from: index, model: model, autoplay: false)
    }

    private mutating func storeBlock(_ id: Int) {
        edits[id, default: [:]][block] = translation.isEmpty ? nil : translation
    }

    @MainActor
    private func save(_ line: SubtitleLine, model: PlayerViewModel) {
        let text = parts.indices.map { i in
            let (value, isTag) = parts[i]
            return isTag ? "{" + value + "}" : edits[line.id]?[i] ?? value
        }.joined()
        if model.document.lines.first(where: { $0.id == line.id })?.text != text {
            model.commitTranslation(id: line.id, text: text)
        }
    }

    @MainActor
    private mutating func move(_ direction: Int, from start: Int, model: PlayerViewModel, autoplay: Bool) -> Bool {
        if model.isPlaying { model.pause() }
        var next = start + direction
        while lines.indices.contains(next) {
            let segments = ASSOverrides.blocks(lines[next].text)
            if let first = segments.firstIndex(where: { !$0.1 }) {
                index = next
                parts = segments
                block = first
                let target = lines[next]
                translation = edits[target.id]?[first] ?? ""
                if autoplay && model.hasVideo && target.isValid && target.start < model.durationMs {
                    model.playSelection(from: target.start, to: target.end)
                } else {
                    model.seek(to: target.start)
                }
                return true
            }
            next += direction
        }
        return false
    }
}
