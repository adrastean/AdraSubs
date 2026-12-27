import Foundation

struct VectorMask {
    enum Segment {
        case line(CGPoint)
        case cubic(CGPoint, CGPoint, CGPoint)

        var points: [CGPoint] {
            switch self {
            case .line(let end): return [end]
            case .cubic(let a, let b, let end): return [a, b, end]
            }
        }

        var end: CGPoint { points.last! }
    }

    var start: CGPoint
    var segments: [Segment] = []
    private var scale = 1

    init(start: CGPoint) { self.start = start }

    init?(_ drawing: String) {
        let fields = drawing.split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count == 1 || fields.count == 2 else { return nil }
        if fields.count == 2 {
            guard let level = Int(fields[0].trimmingCharacters(in: .whitespaces)), (1...16).contains(level) else {
                return nil
            }
            scale = level
        }
        let factor = CGFloat(1 << (scale - 1))
        let tokens = fields.last!.split(whereSeparator: \.isWhitespace)
        var index = 1
        func nextPoint() -> CGPoint? {
            guard index + 1 < tokens.count, let x = Double(tokens[index]), let y = Double(tokens[index + 1]),
                  abs(x) < 1_000_000_000, abs(y) < 1_000_000_000 else { return nil }
            index += 2
            return CGPoint(x: CGFloat(x) / factor, y: CGFloat(y) / factor)
        }
        guard tokens.first == "m", let first = nextPoint() else { return nil }
        start = first
        var command = ""
        while index < tokens.count {
            if tokens[index] == "l" || tokens[index] == "b" {
                command = String(tokens[index])
                index += 1
            }
            guard let a = nextPoint() else { return nil }
            if command == "l" {
                segments.append(.line(a))
            } else if command == "b", let b = nextPoint(), let end = nextPoint() {
                segments.append(.cubic(a, b, end))
            } else { return nil }
        }
    }

    var points: [CGPoint] { [start] + segments.flatMap(\.points) }

    var drawing: String {
        let factor = CGFloat(1 << (scale - 1))
        func pair(_ p: CGPoint) -> String {
            "\(Int((p.x * factor).rounded())) \(Int((p.y * factor).rounded()))"
        }
        var output = (scale == 1 ? "" : "\(scale),") + "m " + pair(start)
        for segment in segments {
            switch segment {
            case .line(let end): output += " l " + pair(end)
            case .cubic(let a, let b, let end): output += " b " + pair(a) + " " + pair(b) + " " + pair(end)
            }
        }
        return output
    }

    private func origin(_ index: Int) -> CGPoint {
        index == 0 ? start : segments[index - 1].end
    }

    private static func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    func point(on index: Int, at t: CGFloat) -> CGPoint {
        let p = origin(index)
        switch segments[index] {
        case .line(let end): return Self.mix(p, end, t)
        case .cubic(let a, let b, let end):
            let q = Self.mix(p, a, t), r = Self.mix(a, b, t), s = Self.mix(b, end, t)
            return Self.mix(Self.mix(q, r, t), Self.mix(r, s, t), t)
        }
    }

    mutating func split(_ index: Int, at t: CGFloat) {
        guard segments.indices.contains(index), t > 0, t < 1 else { return }
        let p = origin(index)
        let midpoint = point(on: index, at: t)
        switch segments[index] {
        case .line(let end):
            segments.replaceSubrange(index...index, with: [.line(midpoint), .line(end)])
        case .cubic(let a, let b, let end):
            let q = Self.mix(p, a, t), r = Self.mix(a, b, t), s = Self.mix(b, end, t)
            segments.replaceSubrange(index...index, with: [
                .cubic(q, Self.mix(q, r, t), midpoint),
                .cubic(Self.mix(r, s, t), s, end)
            ])
        }
        // ASS stores integer coordinates. A finer grid keeps the original outline after saving.
        scale = max(scale, 5)
    }

    mutating func convert(_ index: Int) {
        let p = origin(index)
        switch segments[index] {
        case .line(let end):
            segments[index] = .cubic(Self.mix(p, end, 1 / 3), Self.mix(p, end, 2 / 3), end)
            scale = max(scale, 5)
        case .cubic(_, _, let end): segments[index] = .line(end)
        }
    }

    func nearest(to touch: CGPoint, displayScale: CGSize) -> (index: Int, time: CGFloat)? {
        func distance(_ index: Int, _ t: CGFloat) -> CGFloat {
            let p = point(on: index, at: t)
            return hypot((p.x - touch.x) * displayScale.width, (p.y - touch.y) * displayScale.height)
        }
        var best: (index: Int, time: CGFloat)?
        var radius: CGFloat = 24
        for index in segments.indices {
            var closest: CGFloat = 0
            var smallest = CGFloat.infinity
            for sample in 0...32 {
                let t = CGFloat(sample) / 32
                let d = distance(index, t)
                if d < smallest { closest = t; smallest = d }
            }
            var left = max(0, closest - 1 / 32), right = min(1, closest + 1 / 32)
            for _ in 0..<12 {
                let a = (2 * left + right) / 3, b = (left + 2 * right) / 3
                if distance(index, a) < distance(index, b) { right = b } else { left = a }
            }
            let t = (left + right) / 2
            let d = distance(index, t)
            if d < radius && t > 0.001 && t < 0.999 {
                best = (index, t)
                radius = d
            }
        }
        return best
    }

    mutating func movePoint(_ index: Int, to point: CGPoint) {
        if index == 0 { start = point; return }
        var offset = index - 1
        for i in segments.indices {
            var controls = segments[i].points
            if offset < controls.count {
                controls[offset] = point
                segments[i] = controls.count == 1 ? .line(point) : .cubic(controls[0], controls[1], controls[2])
                return
            }
            offset -= controls.count
        }
    }

    mutating func removePoint(_ index: Int) {
        if index == 0 {
            if !segments.isEmpty { start = segments.removeFirst().end }
            return
        }
        var offset = index - 1
        for i in segments.indices {
            let controls = segments[i].points
            if offset < controls.count {
                if offset == controls.count - 1 { segments.remove(at: i) }
                else { segments[i] = .line(controls.last!) }
                return
            }
            offset -= controls.count
        }
    }

    static func freehand(_ points: [CGPoint], smooth: Bool) -> VectorMask? {
        guard points.count >= 3, let first = points.first else { return nil }
        var mask = VectorMask(start: first)
        if !smooth {
            mask.segments = points.dropFirst().map(Segment.line)
            return mask
        }
        mask.scale = 5
        let count = points.count
        for i in points.indices {
            let previous = points[(i + count - 1) % count], a = points[i]
            let b = points[(i + 1) % count], next = points[(i + 2) % count]
            let c1 = CGPoint(x: a.x + (b.x - previous.x) / 6, y: a.y + (b.y - previous.y) / 6)
            let c2 = CGPoint(x: b.x - (next.x - a.x) / 6, y: b.y - (next.y - a.y) / 6)
            mask.segments.append(.cubic(c1, c2, b))
        }
        return mask
    }
}
