import SwiftUI

enum VisualTool: String, CaseIterable, Identifiable {
    case position = "Konum", move = "Hareket", origin = "Merkez"
    case angle = "Döndür", tilt = "X/Y", scale = "Ölçek"
    case rectangle = "Dikdörtgen", vector = "Vektör"
    case curve = "Bézier", removePoint = "Nokta sil"
    var id: String { rawValue }

    var keys: [String] {
        switch self {
        case .position, .move: return ["pos", "move"]
        case .origin: return ["org"]
        case .angle: return ["fr", "frz"]
        case .tilt: return ["frx", "fry"]
        case .scale: return ["fscx", "fscy"]
        case .rectangle, .vector, .curve, .removePoint: return ["clip", "iclip"]
        }
    }
}

struct VisualEditor: View {
    @ObservedObject var model: PlayerViewModel
    @Binding var line: SubtitleLine
    @Binding var tool: VisualTool
    let size: CGSize
    @State private var initial: String?
    @State private var handle: Int?
    @State private var cursor: CGPoint?

    private var resolution: CGSize { model.document.resolution }
    private var style: [String: String] { model.document.styleFields(line.style) ?? [:] }

    private func point(_ location: CGPoint) -> CGPoint {
        CGPoint(x: (location.x * resolution.width / size.width).rounded(),
                y: (location.y * resolution.height / size.height).rounded())
    }

    private func display(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * size.width / resolution.width, y: point.y * size.height / resolution.height)
    }

    private func values(_ name: String, _ text: String) -> [CGFloat] {
        (ASSOverrides.value(name, in: text) ?? "").components(separatedBy: ",").compactMap {
            guard let number = Double($0.trimmingCharacters(in: .whitespaces)), number.isFinite,
                  abs(number) < 1_000_000 else { return nil }
            return CGFloat(number)
        }
    }

    private func points(_ text: String) -> [CGPoint] {
        let movement = values("move", text)
        let position = values("pos", text)
        let anchor = movement.count >= 4 ? CGPoint(x: movement[0], y: movement[1])
            : position.count == 2 ? CGPoint(x: position[0], y: position[1]) : model.document.anchor(for: line)
        switch tool {
        case .move:
            return [anchor, movement.count >= 4 ? CGPoint(x: movement[2], y: movement[3]) : anchor]
        case .rectangle:
            let rect = values("clip", text) + values("iclip", text)
            guard rect.count == 4 else { return [] }
            return [CGPoint(x: rect[0], y: rect[1]), CGPoint(x: rect[2], y: rect[3])]
        case .vector, .curve, .removePoint:
            let path = ASSOverrides.value("clip", in: text) ?? ASSOverrides.value("iclip", in: text) ?? ""
            guard path.hasPrefix("m ") else { return [] }
            let coordinates = path.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            return stride(from: 0, to: coordinates.count - 1, by: 2).compactMap { index in
                let x = coordinates[index], y = coordinates[index + 1]
                guard x.isFinite, y.isFinite, abs(x) < 1_000_000, abs(y) < 1_000_000 else { return nil }
                return CGPoint(x: x, y: y)
            }
        case .origin, .angle, .tilt:
            let origin = values("org", text)
            return [origin.count == 2 ? CGPoint(x: origin[0], y: origin[1]) : anchor]
        default: return [anchor]
        }
    }

    var body: some View {
        let anchors = points(line.text).map(display)
        Canvas { context, _ in
            var path = Path()
            if tool == .rectangle, anchors.count == 2 {
                path.addRect(CGRect(x: anchors[0].x, y: anchors[0].y,
                                    width: anchors[1].x - anchors[0].x, height: anchors[1].y - anchors[0].y))
            } else if let first = anchors.first {
                path.move(to: first)
                if tool.keys.contains("clip") {
                    var index = 1
                    for command in commands(line.text) {
                        if command == "b", index + 2 < anchors.count {
                            path.addCurve(to: anchors[index + 2], control1: anchors[index], control2: anchors[index + 1])
                            index += 3
                        } else if index < anchors.count {
                            path.addLine(to: anchors[index])
                            index += 1
                        }
                    }
                    path.closeSubpath()
                } else {
                    for p in anchors.dropFirst() { path.addLine(to: p) }
                }
                if tool == .angle {
                    path.addEllipse(in: CGRect(x: first.x - 45, y: first.y - 45, width: 90, height: 90))
                    if let cursor { path.move(to: first); path.addLine(to: cursor) }
                }
            }
            context.stroke(path, with: .color(.mint), lineWidth: 2)
            for (index, p) in anchors.enumerated() {
                let handle = CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)
                context.fill(index == 0 ? Path(handle) : Path(ellipseIn: handle), with: .color(.mint))
                context.stroke(Path(handle), with: .color(.black), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard size.width > 0, size.height > 0 else { return }
                if initial == nil {
                    initial = line.text
                    let closest = anchors.indices.min { distance(anchors[$0], drag.startLocation) < distance(anchors[$1], drag.startLocation) }
                    if let closest, distance(anchors[closest], drag.startLocation) < 22 { handle = closest }
                }
                cursor = drag.location
                update(drag, original: initial ?? line.text)
            }
            .onEnded { _ in
                initial = nil
                handle = nil
                cursor = nil
            })
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func commands(_ text: String) -> [String] {
        let value = ASSOverrides.value("clip", in: text) ?? ASSOverrides.value("iclip", in: text) ?? ""
        var result: [String] = []
        var command = ""
        var numbers = 0
        for token in value.split(whereSeparator: \.isWhitespace) {
            if Double(token) == nil {
                command = String(token)
                numbers = 0
            } else {
                numbers += 1
                if command == "l" && numbers % 2 == 0 { result.append("l") }
                if command == "b" && numbers % 6 == 0 { result.append("b") }
            }
        }
        return result
    }

    private func coordinates(_ p: CGPoint) -> String {
        "\(Int(p.x.rounded())),\(Int(p.y.rounded()))"
    }

    private func update(_ drag: DragGesture.Value, original: String) {
        let position = point(drag.location)
        var anchors = points(original)
        let tag: String
        switch tool {
        case .position: tag = "\\pos(\(coordinates(position)))"
        case .origin: tag = "\\org(\(coordinates(position)))"
        case .move:
            let old = values("move", original)
            let duration = line.end - line.start
            let time = min(duration, max(0, model.currentTimeMs - line.start))
            var first = old.count == 6 ? Int64(old[4]) : 0
            var last = old.count == 6 ? Int64(old[5]) : duration
            let index = anchors[0] == anchors[1] ? 1 : (handle ?? 1)
            anchors[index] = position
            if index == 0 { first = max(0, min(time, last - 1)) }
            else { last = max(first + 1, time == 0 ? duration : time) }
            tag = "\\move(\(coordinates(anchors[0])),\(coordinates(anchors[1])),\(first),\(last))"
        case .angle:
            let center = display(anchors[0])
            let angle = atan2(center.y - drag.location.y, drag.location.x - center.x) * 180 / .pi
            tag = "\\frz\(Int(angle.rounded()))"
        case .tilt:
            let x = Int(((values("frx", original).first ?? 0) + drag.translation.height * 180 / size.height).rounded())
            let y = Int(((values("fry", original).first ?? 0) + drag.translation.width * 180 / size.width).rounded())
            tag = "\\frx\(x)\\fry\(y)"
        case .scale:
            let x = values("fscx", original).first ?? CGFloat(Double(style["scalex"] ?? "") ?? 100)
            let y = values("fscy", original).first ?? CGFloat(Double(style["scaley"] ?? "") ?? 100)
            guard x.isFinite, y.isFinite else { return }
            let horizontal = max(1, min(10000, x + drag.translation.width * 200 / size.width))
            let vertical = max(1, min(10000, y - drag.translation.height * 200 / size.height))
            tag = "\\fscx\(Int(horizontal.rounded()))\\fscy\(Int(vertical.rounded()))"
        case .rectangle:
            let a = handle.map { anchors[1 - $0] } ?? point(drag.startLocation)
            let top = CGPoint(x: min(a.x, position.x), y: min(a.y, position.y))
            let bottom = CGPoint(x: max(a.x, position.x), y: max(a.y, position.y))
            guard top.x < bottom.x, top.y < bottom.y else { return }
            tag = "\\clip(\(coordinates(top)),\(coordinates(bottom)))"
        case .vector, .curve, .removePoint:
            var segments = commands(original)
            if tool == .removePoint {
                guard let handle, anchors.count > 1 else { return }
                anchors.remove(at: handle)
                segments = Array(repeating: "l", count: anchors.count - 1)
            } else if let handle {
                anchors[handle] = position
            } else if tool == .curve, let last = anchors.last {
                let dx = position.x - last.x, dy = position.y - last.y
                anchors.append(CGPoint(x: last.x + dx / 3 - dy / 4, y: last.y + dy / 3 + dx / 4))
                anchors.append(CGPoint(x: last.x + dx * 2 / 3 - dy / 4, y: last.y + dy * 2 / 3 + dx / 4))
                anchors.append(position)
                segments.append("b")
            } else {
                if !anchors.isEmpty { segments.append("l") }
                anchors.append(position)
            }
            let path = anchors.map { "\(Int($0.x)) \(Int($0.y))" }
            var drawing = "m " + path[0]
            var index = 1
            for segment in segments {
                let count = segment == "b" ? 3 : 1
                guard index + count <= path.count else { return }
                drawing += " " + segment + " " + path[index..<(index + count)].joined(separator: " ")
                index += count
            }
            tag = "\\clip(\(drawing))"
        }
        let inverse = tool.keys.contains("clip") && ASSOverrides.value("iclip", in: original) != nil
        line.text = ASSOverrides.setting(inverse ? tag.replacingOccurrences(of: "\\clip", with: "\\iclip") : tag,
                                         replacing: tool.keys, in: original)
    }
}
