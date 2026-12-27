import Foundation

@main
struct SubtitleDocumentChecks {
    static func main() throws {
        let source = [
            "[Script Info]",
            "Title: Deneme",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour",
            "Style: Default,Helvetica,42,&H00FFFFFF",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
            "Comment: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Not",
            #"Dialogue: 1,0:00:01.00,0:00:02.00,Default,A,0,0,0,fx,{\i1}Hello, world"#,
            #"Dialogue: 2,0:00:02.00,0:00:04.00,Default,,0,0,0,,{\pos(10,20)}İkinci"#,
            "[Aegisub Project Garbage]",
            "Video File: clip.mp4",
            ""
        ].joined(separator: "\r\n")
        let document = SubtitleDocument(source)
        precondition(document.script == source && document.lines.count == 2)
        var edited = document.lines[0]
        edited.start = 1130
        edited.text = "Merhaba, dünya"
        let script = document.scriptReplacing(edited, with: [edited])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ass")
        try Data(script.utf8).write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let reopened = SubtitleDocument(try String(contentsOf: url, encoding: .utf8))
        precondition(reopened.lines[0].start == 1130 && reopened.lines[0].text == edited.text)
        precondition(reopened.lines[1] == document.lines[1])
        precondition(reopened.script.contains("Default,A,0,0,0,fx,Merhaba, dünya"))
        precondition(reopened.script.contains("Comment: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Not\r\n"))
        precondition(reopened.script.hasSuffix("[Aegisub Project Garbage]\r\nVideo File: clip.mp4\r\n"))
        precondition(reopened.shifted(by: -1200) == nil)
        let shifted = SubtitleDocument(reopened.shifted(by: 100)!)
        precondition(shifted.lines[1].end == 4100)
        var fields = reopened.styleFields("Default")!
        fields["name"] = "Kopya"
        let copy = SubtitleDocument(reopened.styleScript("Default", fields: fields, copy: true)!)
        precondition(copy.styles == ["Default", "Kopya"] && copy.lines.count == 2)
        let visual = ASSOverrides.setting(#"\pos(40,60)"#, replacing: ["pos", "move"],
                                          in: #"{\move(1,2,3,4)\t(0,200,\frz90)\i1}Merhaba"#)
        precondition(visual == #"{\pos(40,60)\t(0,200,\frz90)\i1}Merhaba"#)
        precondition(ASSOverrides.value("pos", in: visual) == "40,60")
        edited.text = #"{\i1}{\k20}Mer{\kf67}haba"#
        var karaoke = KaraokeTrack(edited)
        precondition(karaoke.text == edited.text && karaoke.boundaries == [0, 20, 87])
        karaoke.moveBoundary(1, to: 30)
        precondition(karaoke.boundaries == [0, 30, 87])
        karaoke.join(0)
        karaoke.split(0, at: karaoke.splitPoints(0)[1])
        precondition(karaoke.parts.map(\.text) == ["Me", "rhaba"] && karaoke.boundaries.last == 87)
        let selected = Set([document.lines[1].id])
        let batch = SubtitleDocument(document.editing(selected) { [$0, $0] })
        precondition(batch.lines.count == 3 && batch.lines[0] == document.lines[0])
        let partial = SubtitleDocument(document.shifted(by: 100, selection: selected)!)
        precondition(partial.lines[0].start == 1000 && partial.lines[1].start == 2100)
        let srt = "1\r\n00:00:01,230 --> 00:00:03,450\r\n<i>Merhaba</i>\r\nDünya\r\n"
        let imported = try SubRip.parse(srt, template: "[Events]\n")
        let parsed = SubtitleDocument(imported)
        precondition(parsed.lines.count == 1 && parsed.lines[0].start == 1230)
        precondition(SubRip.export(parsed) == srt)
    }
}
