import SwiftUI

// The macOS runner exercises the actual view model without the device-only renderer.
final class LibAssRenderer {
    static let sampleASS = """
    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Hello
    """
    init?(frameWidth: Int, frameHeight: Int) {}
    func updateFrameSize(width: Int, height: Int) {}
    func loadScript(_ script: String) -> Bool { true }
    func renderFrame(atMs: Int64) -> (image: CGImage?, changed: Bool) { (nil, false) }
}

@main
struct EditorChecks {
    @MainActor static func main() {
        let model = PlayerViewModel()
        let line = model.document.lines[0]
        model.edit(line)
        let stale = model.draftBinding!.text
        stale.wrappedValue = "Changed"
        precondition(model.draft?.text == "Changed")
        model.cancelEdit()
        stale.wrappedValue = "Late"
        precondition(model.draft == nil && model.document.lines == [line])
        model.edit(line)
        stale.wrappedValue = "Late"
        precondition(model.draft == line)
        let deleted = model.draftBinding!
        model.apply([])
        precondition(model.document.lines.isEmpty && model.draft == nil)
        precondition(deleted.wrappedValue == line)
        deleted.wrappedValue = line
        precondition(model.draft == nil)
        model.undo()
        precondition(model.document.lines == [line])
        model.addLine()
        model.cancelEdit()
        precondition(model.draft == nil && model.document.lines == [line])
    }
}
