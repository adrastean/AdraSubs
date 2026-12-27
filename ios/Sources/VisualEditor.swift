import SwiftUI

enum VisualTool: String, CaseIterable, Identifiable {
    case position = "Konum", move = "Hareket", origin = "Merkez"
    case angle = "Döndür", tilt = "X/Y", scale = "Ölçek"
    case rectangle = "Dikdörtgen", vector = "Vektör"
    case curve = "Bézier", removePoint = "Nokta sil"
    case split = "Eğri böl", convert = "Doğru / eğri"
    case freehand = "Serbest çizim", smooth = "Yumuşak çizim"
    var id: String { rawValue }

    var keys: [String] {
        switch self {
        case .position, .move: return ["pos", "move"]
        case .origin: return ["org"]
        case .angle: return ["fr", "frz"]
        case .tilt: return ["frx", "fry"]
        case .scale: return ["fscx", "fscy"]
        case .rectangle, .vector, .curve, .removePoint, .split, .convert, .freehand, .smooth: return ["clip", "iclip"]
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
    @State private var stroke: [CGPoint] = []

    private func mask(_ text: String) -> VectorMask? {
        let drawing = ASSOverrides.value("clip", in: text) ?? ASSOverrides.value("iclip", in: text)
        return drawing.flatMap(VectorMask.init)
    }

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
        case .vector, .curve, .removePoint, .split, .convert, .freehand, .smooth:
            return mask(text)?.points ?? []
        case .origin, .angle, .tilt:
            let origin = values("org", text)
            return [origin.count == 2 ? CGPoint(x: origin[0], y: origin[1]) : anchor]
        default: return [anchor]
        }
    }

    var body: some View {
        let vector = tool.keys.contains("clip") && tool != .rectangle ? mask(line.text) : nil
        let anchors = (vector?.points ?? points(line.text)).map(display)
        Canvas { context, _ in
            var path = Path()
            if !stroke.isEmpty {
                path.addLines(stroke.map(display))
            } else if tool == .rectangle, anchors.count == 2 {
                path.addRect(CGRect(x: anchors[0].x, y: anchors[0].y,
                                    width: anchors[1].x - anchors[0].x, height: anchors[1].y - anchors[0].y))
            } else if let first = anchors.first {
                path.move(to: first)
                if let vector {
                    for segment in vector.segments {
                        switch segment {
                        case .line(let end): path.addLine(to: display(end))
                        case .cubic(let a, let b, let end):
                            path.addCurve(to: display(end), control1: display(a), control2: display(b))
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
            for (index, p) in anchors.enumerated() where stroke.isEmpty {
                let handle = CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)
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
                    if let closest, distance(anchors[closest], drag.startLocation) < 26 { handle = closest }
                }
                cursor = drag.location
                if tool == .freehand || tool == .smooth {
                    if stroke.isEmpty { stroke.append(point(drag.startLocation)) }
                    if let last = stroke.last, distance(display(last), drag.location) >= 4 {
                        stroke.append(point(drag.location))
                    }
                } else if tool != .split && tool != .convert {
                    update(drag, original: initial ?? line.text)
                }
            }
            .onEnded { drag in
                if let initial, size.width > 0, size.height > 0 {
                    if tool == .freehand || tool == .smooth {
                        let end = point(drag.location)
                        if stroke.last != end && stroke.first != end { stroke.append(end) }
                        if let drawing = VectorMask.freehand(stroke, smooth: tool == .smooth) {
                            applyMask(drawing, original: initial)
                        }
                    } else if tool == .split || tool == .convert {
                        editSegment(at: drag.location, original: initial)
                    }
                }
                stroke.removeAll()
                initial = nil
                handle = nil
                cursor = nil
            })
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func editSegment(at location: CGPoint, original: String) {
        guard var vector = mask(original) else { return }
        if vector.segments.last?.end != vector.start { vector.segments.append(.line(vector.start)) }
        let scale = CGSize(width: size.width / resolution.width, height: size.height / resolution.height)
        guard let hit = vector.nearest(to: point(location), displayScale: scale) else { return }
        if tool == .split { vector.split(hit.index, at: hit.time) }
        else { vector.convert(hit.index) }
        if case .line(let end)? = vector.segments.last, end == vector.start { vector.segments.removeLast() }
        applyMask(vector, original: original)
    }

    private func applyMask(_ vector: VectorMask, original: String) {
        let name = ASSOverrides.value("iclip", in: original) == nil ? "clip" : "iclip"
        line.text = ASSOverrides.setting("\\\(name)(\(vector.drawing))", replacing: tool.keys, in: original)
    }

    private func coordinates(_ p: CGPoint) -> String {
        "\(Int(p.x.rounded())),\(Int(p.y.rounded()))"
    }

    private func update(_ drag: DragGesture.Value, original: String) {
        let position = point(drag.location)
        var anchors = tool.keys.contains("clip") && tool != .rectangle ? [] : points(original)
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
        case .split, .convert, .freehand, .smooth: return
        case .vector, .curve, .removePoint:
            guard var vector = mask(original) else {
                if tool != .removePoint { applyMask(VectorMask(start: position), original: original) }
                return
            }
            if tool == .removePoint {
                guard let handle else { return }
                vector.removePoint(handle)
            } else if let handle {
                vector.movePoint(handle, to: position)
            } else if tool == .curve {
                let last = vector.segments.last?.end ?? vector.start
                let dx = position.x - last.x, dy = position.y - last.y
                let a = CGPoint(x: last.x + dx / 3 - dy / 4, y: last.y + dy / 3 + dx / 4)
                let b = CGPoint(x: last.x + dx * 2 / 3 - dy / 4, y: last.y + dy * 2 / 3 + dx / 4)
                vector.segments.append(.cubic(a, b, position))
            } else {
                vector.segments.append(.line(position))
            }
            applyMask(vector, original: original)
            return
        }
        let inverse = tool.keys.contains("clip") && ASSOverrides.value("iclip", in: original) != nil
        line.text = ASSOverrides.setting(inverse ? tag.replacingOccurrences(of: "\\clip", with: "\\iclip") : tag,
                                         replacing: tool.keys, in: original)
    }
}

struct VisualToolBar: View {
    @Binding var tool: VisualTool

    private func symbol(_ item: VisualTool) -> String {
        switch item {
        case .position: return "move.3d"
        case .move: return "arrow.right"
        case .origin: return "scope"
        case .angle: return "rotate.right"
        case .tilt: return "rotate.3d"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        case .rectangle: return "rectangle.dashed"
        case .vector: return "point.topleft.down.curvedto.point.bottomright.up"
        case .curve: return "scribble"
        case .removePoint: return "minus.circle"
        case .split: return "scissors"
        case .convert: return "arrow.triangle.2.circlepath"
        case .freehand: return "pencil"
        case .smooth: return "paintbrush"
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(VisualTool.allCases) { item in
                        Button { tool = item } label: {
                            VStack(spacing: 5) {
                                Image(systemName: symbol(item)).font(.body)
                                Text(ui(item.rawValue)).font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 10)
                            .frame(minWidth: 68, minHeight: 56)
                            .foregroundStyle(tool == item ? Color.white : Color.primary)
                            .background(tool == item ? Color.indigo : Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 10))
                        }
                        .id(item)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .onAppear { proxy.scrollTo(tool, anchor: .center) }
            .onChange(of: tool) { value in withAnimation { proxy.scrollTo(value, anchor: .center) } }
        }
    }
}
