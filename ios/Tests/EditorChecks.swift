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
    func refreshFonts() {}
    func loadScript(_ script: String) -> Bool { true }
    func renderFrame(atMs: Int64) -> (image: CGImage?, changed: Bool) { (nil, false) }
}

@main
struct EditorChecks {
    @MainActor static func main() async throws {
        let mkv = URL(fileURLWithPath: "ios/Tests/playback.mkv")
        let stream = try MKVStream(mkv)
        let initial = try stream.frame(at: 0)
        precondition(initial.time == 0 && initial.image?.width == 160 && stream.duration == 2000)
        precondition(stream.nextTime == 40)
        let reduced = try stream.frame(at: 10, maxWidth: 80)
        precondition(reduced.image?.width == 80 && reduced.image?.height == 45)
        let same = try stream.frame(at: 20, maxWidth: 80)
        precondition(same.time == 0 && same.image == nil)
        let restored = try stream.frame(at: 20)
        precondition(restored.image?.width == 160)
        let forward = try stream.frame(at: initial.time, direction: 1)
        precondition(forward.time == 40 && forward.image != nil)
        let jumped = try stream.frame(at: 1285)
        precondition(jumped.time == 1280 && jumped.image != nil)
        let backward = try stream.frame(at: jumped.time, direction: -1)
        precondition(backward.time == 1240 && backward.image != nil)
        let audio = try MKVStream(mkv, audio: true)
        try audio.seekAudio(1000)
        let samples = audio.samples(4800)
        precondition(samples.count == 9600 && samples.contains { abs($0) > 0.05 })
        let frames = try await MKVStream.keyframes(mkv)
        precondition(frames.times.count == 50 && frames.keys.contains(10))
        let waveform = try await MKVStream.waveform(mkv, start: 1000, length: 100)
        precondition(waveform.count == 1600 && waveform.contains { abs($0) > 0.05 })
        let mixed = URL(fileURLWithPath: "ios/Tests/subtitles.mkv")
        let tracks = try await MKVSubtitles.tracks(mixed)
        precondition(tracks.map(\.id) == [2, 3] && tracks.map(\.codec) == ["ass", "subrip"])
        precondition(tracks[0].title.contains("TUR") && tracks[1].title.contains("Türkçe SRT"))
        for track in tracks {
            let script = try await MKVSubtitles.extract(mixed, track: track, template: "[Events]\n")
            let document = SubtitleDocument(script)
            precondition(document.lines.map(\.text) == ["İlk ışık", "İkinci\\Nsatır"])
            precondition(document.lines.map(\.start) == [200, 1500] && document.lines.map(\.end) == [1200, 2500])
            if track.codec == "ass" { precondition(document.styleFields("Default")?["fontname"] == "Arial") }
        }
        let pgsTracks = try await MKVSubtitles.tracks(URL(fileURLWithPath: "ios/Tests/pgs.mkv"))
        precondition(pgsTracks.count == 2 && pgsTracks.allSatisfy { $0.pgs })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(UUID().uuidString)
        let media = folder.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media.appendingPathComponent("Season"), withIntermediateDirectories: true)
        try Data([1, 2]).write(to: media.appendingPathComponent("Season/1.MKV"))
        try Data([3]).write(to: media.appendingPathComponent("2.mp4"))
        precondition(LibraryVideo.list(in: root).isEmpty)
        try LibraryVideo.archive(["Season/1.MKV", "2.mp4", "readme.txt"], in: folder)
        let videos = LibraryVideo.list(in: root)
        precondition(videos.count == 2 && videos.reduce(0) { $0 + $1.bytes } == 3)
        try videos[0].save(script: "first", position: 410)
        try videos[1].save(script: "second", position: 820)
        let firstSession = try videos[0].read()
        precondition(firstSession?.script == "first" && firstSession?.position == 410)
        try videos[0].delete()
        let remaining = LibraryVideo.list(in: root)
        let secondSession = try remaining.first?.read()
        precondition(remaining.count == 1 && secondSession?.script == "second" && secondSession?.position == 820)
        try remaining[0].delete()
        precondition(!FileManager.default.fileExists(atPath: folder.path))
        let defaults = UserDefaults.standard
        defaults.set("en", forKey: "interfaceLanguage")
        precondition(ui("Satır") == "Line" && ui("Stiller") == "Styles")
        defaults.set("tr", forKey: "interfaceLanguage")
        precondition(ui("Satır") == "Satır")
        defaults.removeObject(forKey: "interfaceLanguage")
        precondition(ASSColor("#12AB34")?.ass == "&H0034AB12")
        precondition(ASSColor("&H7F34AB12&")?.hex == "#12AB3480")
        precondition(ASSColor("#12AB3480")?.ass == "&H7F34AB12")
        precondition(ASSColor("#12345") == nil && ASSColor("#xyzxyz") == nil)
        let colored = ASSColor("#FF0000")!.applying(to: #"{\clip(0,0,1,1)\c&H000000&\i1}Hi"#)
        precondition(colored == #"{\c&H0000FF&\1a&H00&\clip(0,0,1,1)\i1}Hi"#)
        let model = PlayerViewModel()
        model.loadVideo(url: mkv)
        for _ in 0..<200 where !model.hasVideo { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(model.videoURL == mkv && model.mkvImage != nil && model.player.currentItem == nil)
        model.stepFrame(1)
        model.stepFrame(1)
        for _ in 0..<200 where model.currentTimeMs != 80 { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(model.currentTimeMs == 80)
        model.closeVideo()
        let line = model.document.lines[0]
        precondition(model.activeLines == [line.id])
        model.seek(to: line.end)
        precondition(model.activeLines.isEmpty)
        model.seek(to: line.start)
        precondition(model.activeLines == [line.id])
        model.commitTranslation(id: line.id, text: "Çeviri\nİkinci satır")
        precondition(model.document.lines.first?.text == "Çeviri\\Nİkinci satır")
        precondition(SubtitleDocument(model.document.script).lines.first?.text == model.document.lines.first?.text)
        model.undo()
        precondition(model.document.lines == [line])
        model.edit(line)
        let stale = model.draftBinding!.text
        stale.wrappedValue = "Changed"
        precondition(model.draft?.text == "Changed")
        model.cancelEdit()
        stale.wrappedValue = "Late"
        precondition(model.draft == nil && model.document.lines == [line])
        let url = URL(fileURLWithPath: "ios/Tests/cues.mp4")
        let choices = try await EmbeddedSubtitles.tracks(url)
        precondition(choices.count == 1)
        let script = try await EmbeddedSubtitles.extract(url, id: choices[0].id, template: model.subtitleTemplate)
        let cues = SubtitleDocument(script).lines
        precondition(cues.map(\.text) == ["İlk ışık", "İkinci\\Nsatır"])
        precondition(cues.map(\.start) == [200, 1500] && cues.map(\.end) == [1200, 2500])
        precondition(EmbeddedSubtitles.decode([0, 5, 1], codec: 0x74783367) == nil)
        let vtt = [UInt8](arrayLiteral: 0,0,0,18) + Array("vttc".utf8) + [0,0,0,10] + Array("paylOK".utf8)
        precondition(EmbeddedSubtitles.decode(vtt, codec: 0x77767474) == "OK")
        let burned = URL(fileURLWithPath: "ios/Tests/burned.mp4")
        let scanned = try await SubtitleOCR.scan(burned, area: .bottom, step: 250, language: "en") { _ in }
        precondition(scanned.map(\.text) == ["HELLO WORLD", "SECOND LINE"], "\(scanned)")
        precondition(scanned.map(\.start) == [250, 1500] && scanned.map(\.end) == [1250, 2750], "\(scanned)")
        let mkvOCR = try await MKVStream.scan(burned.deletingPathExtension().appendingPathExtension("mkv"),
                                              area: .bottom, step: 250, language: "en") { _ in }
        precondition(mkvOCR.map(\.row) == scanned.map(\.row), "\(mkvOCR)")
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
        let styles = "[V4+ Styles]\nFormat: Name,Fontname,Fontsize,ScaleX,Spacing,BorderStyle\nStyle: Default,Arial,40,100,0,1\n"
        let five = model.subtitleTemplate + String(repeating: "Dialogue: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Test\n", count: 5)
        model.commitEdit(styles + five)
        model.edit(model.document.lines[0])
        model.draftBinding?.wrappedValue.text = "Taslak"
        var fields = model.document.styleFields("Default")!
        fields["fontname"] = "Helvetica"
        fields["scalex"] = "120"
        fields["spacing"] = "2.5"
        fields["borderstyle"] = "3"
        model.commitEdit(model.document.styleScript("Default", fields: fields, copy: false)!, keepingDraft: true)
        precondition(model.draft?.text == "Taslak" && model.document.lines.count == 5)
        precondition(model.document.lines.allSatisfy { model.document.styleFields($0.style) == fields })
        model.cancelEdit()
        fields["name"] = "Yeni"
        let renamed = SubtitleDocument(model.document.styleScript("Default", fields: fields, copy: false)!)
        precondition(renamed.lines.allSatisfy { $0.style == "Yeni" })
        model.undo()
        precondition(model.document.styleFields("Default")?["fontname"] == "Arial")

        model.loadVideo(url: burned)
        for _ in 0..<200 where !model.hasVideo { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(model.hasVideo)
        model.commitEdit(model.subtitleTemplate + #"""
        Dialogue: 0,0:00:00.00,0:00:00.50,Default,,0,0,0,,First{\i1} part
        Dialogue: 0,0:00:00.50,0:00:01.00,Default,,0,0,0,,{\an8}
        Dialogue: 0,0:00:01.00,0:00:01.50,Default,,0,0,0,,Second
        """#)
        var session = TranslationSession(lines: model.document.lines)
        precondition(session.start(model) && !session.canGoBack && !model.isPlaying)
        session.translation = "İlk"
        precondition(session.advance(model) && session.original == " part" && !model.isPlaying)
        session.translation = " bölüm"
        precondition(session.advance(model) && model.isPlaying && model.currentTimeMs == 1000)
        precondition(session.index == 2 && session.canGoBack)
        session.translation = "İkinci"
        session.previous(model)
        precondition(!model.isPlaying && session.index == 0 && session.translation == "İlk")
        precondition(session.original == "First" && model.document.lines[2].text == "İkinci")
        session.translation = "Birinci"
        precondition(session.advance(model) && session.translation == " bölüm")
        precondition(session.advance(model) && session.translation == "İkinci" && model.isPlaying)
        precondition(model.document.lines[0].text == #"Birinci{\i1} bölüm"#)
        precondition(!session.advance(model) && !model.isPlaying)
        model.closeVideo()
        var textOnly = TranslationSession(lines: [model.document.lines[0], model.document.lines[2]])
        precondition(textOnly.start(model) && textOnly.advance(model) && textOnly.advance(model))
        precondition(!model.isPlaying && model.currentTimeMs == 1000)
    }
}
