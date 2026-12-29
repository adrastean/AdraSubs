import Foundation
import CoreGraphics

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
        let fromTXT = try SubtitleDocument(SubtitleDocument.fromText("İlk\r\n\r\nMetin, iki", template: "[Events]\n"))
        precondition(fromTXT.lines.map(\.start) == [0, 2000] && fromTXT.plainText == "İlk\nMetin, iki")
        precondition(document.plainText == "Hello, world\nİkinci")
        let pairIDs = Set(document.lines.map(\.id))
        let importedFrames = try TimingProcessor.frameNumbers("# keyframe format v1\r\nfps 0\r\n5\r\n0\r\n5", count: 6)
        precondition(importedFrames == [0, 5])
        precondition((try? TimingProcessor.frameNumbers("# keyframe format v1\nfps 0\n6", count: 6)) == nil)
        let moved = SubtitleDocument(document.moving([document.lines[0].id], down: true))
        precondition(moved.lines[0].text == document.lines[1].text && moved.comments == document.comments)
        let exportSource = SubtitleDocument(source.replacingOccurrences(of: #"{\i1}"#, with:
            #"{\fnArial\k50\move(1,2,3,4,100,200)\fad(200,300)\t(0,400,\fs35)}"#))
        precondition(exportSource.usedFonts == ["Arial", "Helvetica"])
        let filters = SubtitleDocument.ExportOptions(visibleAt: 1000, omitComments: true,
                                                    cleanProject: true, fixStyles: true, scale: 2)
        let filtered = SubtitleDocument(exportSource.exported(filters))
        precondition(filtered.lines.count == 1 && filtered.comments.isEmpty && !filtered.script.contains("clip.mp4"))
        precondition(filtered.lines[0].start == 2000 && filtered.lines[0].end == 4000)
        precondition(filtered.lines[0].text.contains(#"\k100\move(1,2,3,4,200,400)\fad(400,600)\t(0,800,\fs35)"#))
        precondition(exportSource.lines[0].start == 1000 && exportSource.script.contains("clip.mp4"))
        let combined = SubtitleDocument(document.joined(pairIDs, mode: .karaoke))
        precondition(combined.lines.count == 1 && combined.lines[0].end == 4000)
        precondition(combined.lines[0].text == #"{\k100}{\i1}Hello, world{\k200}{\pos(10,20)}İkinci"#)
        let gapDoc = SubtitleDocument(source.replacingOccurrences(of: "2,0:00:02.00", with: "2,0:00:02.50"))
        precondition(SubtitleDocument(gapDoc.continuous(pairIDs, adjustStarts: true)!).lines[1].start == 2000)
        precondition(SubtitleDocument(gapDoc.continuous(pairIDs, adjustStarts: false)!).lines[0].end == 2500)
        precondition(SubtitleLine.enteredSeconds("12,5") == 12500)
        precondition(SubtitleLine.enteredSeconds("0.01") == 10)
        precondition(SubtitleLine.enteredSeconds("125") == 125000)
        for invalid in ["", "-2", "3.321", "3600000", "2,1.2", "NaN"] {
            precondition(SubtitleLine.enteredSeconds(invalid) == nil)
        }
        let styled = SubtitleDocument("[V4+ Styles]\nFormat: Name, Bold\nStyle: Default,-1")
        var formatted = document.lines[0]
        precondition(styled.formatState("b", line: formatted) == .on)
        formatted.text = styled.toggling("b", line: formatted)
        precondition(styled.formatState("b", line: formatted) == .off)
        precondition(formatted.text == #"{\b0\i1}Hello, world"#)
        formatted.text = #"{\b0\bord2}A{\r\t(\b0)}B"#
        precondition(styled.formatState("b", line: formatted) == .mixed)
        formatted.text = styled.toggling("b", line: formatted)
        precondition(styled.formatState("b", line: formatted) == .on)
        precondition(formatted.text == #"{\b1\bord2}A{\r\b1\t(\b0)}B"#)
        precondition(document.script == source && document.lines.count == 2)
        var song = document.lines[0]
        song.text = #"{\an8}{\k20}Mer{\k30}haba"#
        let timed = KaraokeTrack(song)
        let template = #"{\kf$kdur\t($START,$end,\blur$i)}"#
        precondition(KaraokeTemplate.render(template, track: timed) == #"{\an8}{\kf20\t(0,200,\blur1)}Mer{\kf30\t(200,500,\blur2)}haba"#)
        precondition(KaraokeTemplate.render(#"{\k$bad}"#, track: timed) == nil)
        for preset in KaraokeTemplate.presets {
            let result = KaraokeTemplate.render(preset, track: timed)!
            precondition(!result.contains("$") && result.hasSuffix("haba"))
            song.text = result
            precondition(KaraokeTrack(song).boundaries == timed.boundaries)
        }
        let commented = SubtitleDocument(document.commenting([document.lines[0].id]))
        precondition(commented.lines.count == 1 && commented.comments.count == 2)
        precondition(commented.commenting([document.lines[0].id], restore: true) == source)
        let updatedInfo = SubtitleDocument(document.updatingInfo(["Title": "Film", "WrapStyle": "3"]))
        precondition(updatedInfo.info("Title") == "Film" && updatedInfo.info("WrapStyle") == "3")
        precondition(updatedInfo.lines.map(\.text) == document.lines.map(\.text))
        let reversed = SubtitleDocument(source.replacingOccurrences(of: "0:00:01.00,0:00:02.00", with: "0:00:05.00,0:00:06.00"))
        let sorted = SubtitleDocument(reversed.sortedLines(by: "start", selection: []))
        precondition(sorted.lines.map(\.start) == [2000, 5000] && sorted.comments == document.comments)
        precondition(document.overlappingLines.isEmpty)
        let overlapping = SubtitleDocument(source.replacingOccurrences(of: "0:00:01.00,0:00:02.00", with: "0:00:01.00,0:00:03.00"))
        precondition(overlapping.overlappingLines == Set(document.lines.map(\.id)))
        precondition(reversed.sortedLines(by: "start", selection: [reversed.lines[0].id]) == reversed.script)
        let tagged = #"İlk{\fn🖊}ışık\Nson"#
        let masked = ASSOverrides.spellText(tagged)
        precondition(masked.utf16.count == tagged.utf16.count && !masked.contains("fn") && masked.hasSuffix("  son"))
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
        checkMasks()
        var processor = TimingProcessor()
        processor.leadIn = 100
        processor.leadOut = 200
        let result = SubtitleDocument(processor.process(document, selection: selected, styles: ["Default"]))
        precondition(result.lines[0] == document.lines[0])
        precondition(result.lines[1].start == 2000 && result.lines[1].end == 4200)
        precondition(processor.process(document, selection: [], styles: ["Other"]) == source)
        processor.leadIn = 0
        processor.leadOut = 0
        processor.gap = 200
        let withGap = SubtitleDocument(source.replacingOccurrences(of: "0:00:02.00,0:00:04.00",
                                                                   with: "0:00:02.20,0:00:04.00"))
        let joined = SubtitleDocument(processor.process(withGap, selection: [], styles: ["Default"]))
        precondition(joined.lines[0].end == 2100 && joined.lines[1].start == 2100)
        processor.startBefore = 50
        processor.keyframes = [1040]
        let snapped = SubtitleDocument(processor.process(document, selection: [], styles: ["Default"]))
        precondition(snapped.lines[0].start == 1040)
        let matching = try document.matching("A", field: "name", mode: "exact", caseSensitive: true, inverted: false)
        precondition(matching == [document.lines[0].id])
        let regex = try document.matching("[İi]kinci$", field: "text", mode: "regex", caseSensitive: false, inverted: false)
        precondition(regex == selected)
        let pasted = SubtitleDocument(document.pasteOver(selected, input: document.copiedRows(matching), keys: ["text"])!)
        precondition(pasted.lines[1].text == document.lines[0].text && pasted.lines[1].start == 2000)
        precondition(document.pasteOver(selected, input: "Metin", keys: ["start"]) == nil)
    }

    private static func checkMasks() {
        let original = VectorMask("m 0 0 b 0 120 120 120 120 0 l 180 60")!
        var split = original
        let hit = split.nearest(to: CGPoint(x: 60, y: 90), displayScale: CGSize(width: 1, height: 1))!
        precondition(hit.index == 0 && abs(hit.time - 0.5) < 0.001)
        split.split(hit.index, at: 0.35)
        let saved = VectorMask(split.drawing)!
        precondition(saved.segments.count == 3 && saved.segments[2].end == CGPoint(x: 180, y: 60))
        for i in 0...100 {
            let time = CGFloat(i) / 100
            let expected = original.point(on: 0, at: time)
            let actual = time <= 0.35 ? saved.point(on: 0, at: time / 0.35)
                : saved.point(on: 1, at: (time - 0.35) / 0.65)
            precondition(hypot(expected.x - actual.x, expected.y - actual.y) < 0.05)
        }
        var line = VectorMask("m 0 0 l 100 0 100 100")!
        line.split(0, at: 0.25)
        precondition(line.segments[0].end.x == 25)
        line.convert(0)
        precondition(line.segments[0].points.count == 3)
        line.convert(0)
        precondition(line.segments[0].points.count == 1)
        let points = [CGPoint.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)]
        let polygon = VectorMask.freehand(points, smooth: false)!
        precondition(VectorMask(polygon.drawing)?.points == points)
        let smooth = VectorMask.freehand(points, smooth: true)!
        precondition(smooth.segments.count == 3 && smooth.segments.last?.end == points.first)
        precondition(VectorMask(smooth.drawing)?.segments.count == 3)
        precondition(VectorMask.freehand([.zero], smooth: false) == nil)
        precondition(VectorMask("m 0 0 b 1 2") == nil)
    }
}
