import Accelerate
import AVFoundation
import SwiftUI

private struct AudioSlice: Sendable {
    let peaks: [Float]
    let spectrum: [[Float]]

    static func read(url: URL, start: Int64, length: Int64) async throws -> AudioSlice {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "mkv" {
            let samples = try await MKVStream.waveform(url, start: start, length: length)
            guard !samples.isEmpty else { throw CocoaError(.fileReadUnsupportedScheme) }
            return try analyze(samples)
        }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(value: start, timescale: 1000),
                                      duration: CMTime(value: length, timescale: 1000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true
        ])
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
        guard reader.startReading() else { throw CocoaError(.fileReadCorruptFile) }
        let count = Int(length) * 16
        var samples = [Float](repeating: 0, count: count)
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            guard time.isFinite else { continue }
            let offset = Int((time * 16000).rounded()) - Int(start) * 16
            let destination = max(0, offset)
            let skip = max(0, -offset) * 4
            let bytes = min(CMBlockBufferGetDataLength(block) - skip, (count - destination) * 4)
            guard bytes > 0 else { continue }
            let result = samples.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: skip, dataLength: bytes,
                                           destination: raw.baseAddress!.advanced(by: destination * 4))
            }
            guard result == noErr else { throw CocoaError(.fileReadCorruptFile) }
        }
        if let error = reader.error { throw error }
        return try analyze(samples)
    }

    private static func analyze(_ samples: [Float]) throws -> AudioSlice {
        let size = 256
        guard let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { vDSP_DFT_DestroySetup(setup) }
        let zero = [Float](repeating: 0, count: size)
        var real = zero
        var imaginary = zero
        var peaks: [Float] = []
        var spectrum: [[Float]] = []
        for index in stride(from: 0, to: samples.count, by: size) {
            try Task.checkCancellation()
            let input = samples[index..<min(index + size, samples.count)]
            peaks.append(input.map { abs($0) }.max() ?? 0)
            var window = zero
            for (i, value) in input.enumerated() {
                window[i] = value * (0.5 - 0.5 * cos(2 * Float.pi * Float(i) / Float(size)))
            }
            vDSP_DFT_Execute(setup, window, zero, &real, &imaginary)
            spectrum.append((0..<32).map { band in
                let power = (band * 4..<band * 4 + 4).map {
                    hypot(real[$0], imaginary[$0])
                }.max() ?? 0
                return min(1, log1p(power) / 3)
            })
        }
        return AudioSlice(peaks: peaks, spectrum: spectrum)
    }
}

struct AudioTimeline: View {
    @ObservedObject var model: PlayerViewModel
    @Binding var line: SubtitleLine
    let url: URL
    @State private var start: Int64
    @State private var length: Int64 = 8000
    @State private var audio: AudioSlice?
    @State private var spectrum = false
    @State private var error = false
    @State private var movingStart: Bool?
    @State private var movingBoundary: Int?
    var karaoke: Binding<KaraokeTrack>?

    init(model: PlayerViewModel, line: Binding<SubtitleLine>, url: URL, karaoke: Binding<KaraokeTrack>? = nil) {
        self.model = model
        self._line = line
        self.url = url
        self.karaoke = karaoke
        self._start = State(initialValue: max(0, line.wrappedValue.start - 1000))
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Button(spectrum ? ui("Dalga") : ui("Spektrum")) { spectrum.toggle() }
                Spacer()
                Button { start = max(0, start - length / 2) } label: { Image(systemName: "chevron.left") }
                Button { length = max(1000, length / 2) } label: { Image(systemName: "plus.magnifyingglass") }
                Button { length = min(16000, length * 2) } label: { Image(systemName: "minus.magnifyingglass") }
                Button { start = min(model.durationMs, start + length / 2) } label: { Image(systemName: "chevron.right") }
            }
            .frame(minHeight: 36)
            GeometryReader { geometry in
                let width = geometry.size.width
                Canvas { context, size in
                    let height = size.height
                    if let audio {
                        let step = width / CGFloat(audio.peaks.count)
                        for (i, peak) in audio.peaks.enumerated() {
                            let x = CGFloat(i) * step
                            if spectrum {
                                for (j, level) in audio.spectrum[i].enumerated() where level > 0.05 {
                                    let cell = CGRect(x: x, y: height * CGFloat(31 - j) / 32,
                                                      width: step, height: height / 32)
                                    context.fill(Path(cell), with: .color(.cyan.opacity(Double(level))))
                                }
                            } else {
                                let amplitude = min(1, CGFloat(peak) * 2) * height / 2
                                let bar = CGRect(x: x, y: height / 2 - amplitude, width: step, height: 2 * amplitude)
                                context.fill(Path(bar), with: .color(.gray))
                            }
                        }
                    }
                    let x1 = position(line.start, width)
                    let x2 = position(line.end, width)
                    if x2 > x1 {
                        context.fill(Path(CGRect(x: x1, y: 0, width: x2 - x1, height: height)),
                                     with: .color(.mint.opacity(0.2)))
                    }
                    for x in [x1, x2] {
                        context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: height)), with: .color(.mint))
                    }
                    if let karaoke {
                        for time in karaoke.wrappedValue.boundaries.dropFirst().dropLast() {
                            let x = position(line.start + time * 10, width)
                            context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: height)), with: .color(.orange))
                        }
                    }
                }
                .background(Color.black)
                .overlay(alignment: .leading) {
                    AudioCursor(clock: model.clock, start: start, length: length, width: width)
                }
                .overlay {
                    if error { Text(ui("Ses okunamadı")).font(.caption).foregroundStyle(.white) }
                    else if audio == nil { ProgressView().tint(.white) }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    guard width > 0 else { return }
                    let time = start + Int64((drag.location.x / width * CGFloat(length) / 10).rounded()) * 10
                    let target = min(model.durationMs / 10 * 10, max(0, time))
                    if let karaoke {
                        let times = karaoke.wrappedValue.boundaries
                        if movingBoundary == nil {
                            let nearest = times.indices.dropFirst().dropLast().min {
                                abs(position(line.start + times[$0] * 10, width) - drag.startLocation.x)
                                    < abs(position(line.start + times[$1] * 10, width) - drag.startLocation.x)
                            }
                            if let nearest, abs(position(line.start + times[nearest] * 10, width) - drag.startLocation.x) < 18 {
                                movingBoundary = nearest
                            }
                        }
                        if let movingBoundary {
                            karaoke.wrappedValue.moveBoundary(movingBoundary, to: (target - line.start) / 10)
                        }
                        model.seek(to: target)
                        return
                    }
                    if movingStart == nil {
                        let x = drag.startLocation.x
                        let left = abs(x - position(line.start, width))
                        let right = abs(x - position(line.end, width))
                        if min(left, right) < 16 { movingStart = left < right }
                    }
                    if movingStart == true, target < line.end { line.start = target }
                    if movingStart == false, target > line.start { line.end = target }
                    model.seek(to: target)
                }.onEnded { _ in
                    movingStart = nil
                    movingBoundary = nil
                })
            }
            .frame(height: 85)
        }
        .task(id: "\(url)-\(start)-\(length)") {
            audio = nil
            error = false
            do {
                let result = try await AudioSlice.read(url: url, start: start, length: length)
                if !Task.isCancelled { audio = result }
            } catch {
                if !Task.isCancelled { self.error = true }
            }
        }
    }

    private func position(_ time: Int64, _ width: CGFloat) -> CGFloat {
        CGFloat(time - start) * width / CGFloat(length)
    }
}

private struct AudioCursor: View {
    @ObservedObject var clock: PlaybackClock
    let start: Int64
    let length: Int64
    let width: CGFloat

    var body: some View {
        let x = CGFloat(clock.time - start) * width / CGFloat(length)
        if x >= 0 && x <= width {
            Rectangle().fill(.white).frame(width: 1).offset(x: x).allowsHitTesting(false)
        }
    }
}
