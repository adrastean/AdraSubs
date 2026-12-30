import AVFoundation
import QuartzCore

// One decoder per serial worker. The playback and waveform readers never share a cursor.
final class MKVStream: @unchecked Sendable {
    private let reader: OpaquePointer

    init(_ url: URL, audio: Bool = false) throws {
        guard let handle = mkvOpen(url.path, audio) else { throw CocoaError(.fileReadCorruptFile) }
        reader = handle
    }

    deinit { mkvClose(reader) }

    var duration: Int64 { mkvDuration(reader) }
    var aspect: CGFloat { CGFloat(mkvAspect(reader)) }

    var nextTime: Int64 { mkvNextTime(reader) }

    func frame(at time: Int64, direction: Int = 0, maxWidth: Int = 1920) throws -> (time: Int64, image: CGImage?) {
        var image: CGImage?
        let pts = mkvFrame(reader, time, Int32(direction), Int32(maxWidth)) { bytes, width, height in
            let w = Int(width), h = Int(height)
            guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: w * h * 4,
                                                releaseData: { _, data, _ in
                free(UnsafeMutableRawPointer(mutating: data))
            }) else { free(bytes); return }
            let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
            image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: 4 * w, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: flags), provider: provider,
                            decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        guard pts >= 0 else { throw CocoaError(.fileReadCorruptFile) }
        return (pts, image)
    }

    func seekAudio(_ time: Int64) throws {
        guard mkvAudioSeek(reader, time) else { throw CocoaError(.fileReadCorruptFile) }
    }

    func samples(_ count: Int) -> [Float] {
        var data = [Float](repeating: 0, count: count * 2)
        let frames = Int(mkvAudio(reader, &data, Int32(count)))
        if frames < count { data.removeLast((count - frames) * 2) }
        return data
    }

    static func waveform(_ url: URL, start: Int64, length: Int64) async throws -> [Float] {
        let stream = try MKVStream(url, audio: true)
        try stream.seekAudio(start)
        var samples: [Float] = []
        for _ in 0..<Int((length + 99) / 100) {
            try Task.checkCancellation()
            let chunk = stream.samples(4800)
            for i in stride(from: 0, to: chunk.count, by: 6) {
                samples.append((chunk[i] + chunk[i + 1]) / 2)
            }
        }
        return samples
    }

    static func scan(_ url: URL, area: SubtitleOCR.Area, step: Int64, language: String,
                     progress: @MainActor (Double) -> Void) async throws -> [SubtitleOCR.Cue] {
        let stream = try MKVStream(url)
        var previous: CGImage?
        return try await SubtitleOCR.scanFrames(duration: stream.duration, area: area, step: step,
                                                language: language, progress: progress) { time in
            if let image = try stream.frame(at: time).image { previous = image }
            return previous
        }
    }

    static func keyframes(_ url: URL) async throws -> (times: [Int64], keys: [Int]) {
        let stream = try MKVStream(url)
        var frames: [(time: Int64, key: Bool)] = []
        guard mkvPackets(stream.reader, { time, key in
            if time >= 0 { frames.append((time, key)) }
            return !Task.isCancelled
        }) else { throw CocoaError(.fileReadCorruptFile) }
        frames.sort { $0.time < $1.time }
        return (frames.map { $0.time }, frames.indices.filter { frames[$0].key })
    }
}

@MainActor
final class MKVPlayback {
    let video: MKVStream
    let first: CGImage
    private let audio: MKVStream?
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    private let videoQueue = DispatchQueue(label: "AdraSubs.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "AdraSubs.audio", qos: .userInitiated)
    private var videoBusy = false
    private var lastImage: CGImage?
    private var pending: (time: Int64, step: Int, width: Int, completion: (Int64, CGImage?) -> Void)?
    private var displayedTime: Int64 = 0
    private var nextTime: Int64 = 0
    private var displayedWidth = 0
    private var generation = 0
    private var queued: Int64 = 0
    private var filling = false
    private var ended = false
    private var origin: Int64 = 0
    private var hostStart: CFTimeInterval?

    static func open(_ url: URL) async throws -> MKVPlayback {
        let (video, image, audio) = try await Task.detached(priority: .userInitiated) {
            let video = try MKVStream(url)
            guard video.duration > 0, video.duration < 3_600_000_000,
                  video.aspect.isFinite, video.aspect > 0, let image = try video.frame(at: 0).image
            else { throw CocoaError(.fileReadCorruptFile) }
            return (video, image, try? MKVStream(url, audio: true))
        }.value
        return MKVPlayback(video: video, image: image, audio: audio)
    }

    private init(video: MKVStream, image: CGImage, audio: MKVStream?) {
        self.video = video
        self.first = image
        self.lastImage = image
        self.audio = audio
        if audio != nil {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
    }

    func show(_ time: Int64, step: Int = 0, width: Int = 1920, completion: @escaping (Int64, CGImage?) -> Void) {
        pending = (time, step, width, completion)
        decodeNext()
    }

    private func decodeNext() {
        guard !videoBusy, let target = pending else { return }
        pending = nil
        if target.step == 0, target.width == displayedWidth,
           target.time >= displayedTime, target.time < nextTime {
            target.completion(displayedTime, lastImage)
            return
        }
        videoBusy = true
        videoQueue.async { [weak self, video] in
            let frame = try? video.frame(at: target.time, direction: target.step, maxWidth: target.width)
            let next = video.nextTime
            DispatchQueue.main.async {
                guard let self else { return }
                self.videoBusy = false
                if let frame {
                    self.displayedTime = frame.time
                    self.displayedWidth = target.width
                    self.nextTime = next
                    if let image = frame.image { self.lastImage = image }
                    target.completion(frame.time, self.lastImage)
                } else {
                    target.completion(target.time, nil)
                }
                self.decodeNext()
            }
        }
    }

    func stop() {
        generation += 1
        if audio != nil {
            node.stop()
            engine.stop()
        }
        filling = false
        hostStart = nil
    }

    func play(at time: Int64) {
        stop()
        origin = time
        queued = 0
        ended = false
        guard audio != nil else { hostStart = CACurrentMediaTime(); return }
        fill()
    }

    private func fill() {
        guard let audio, !ended, !filling else { return }
        filling = true
        let id = generation
        let seek = queued == 0 ? origin : nil
        let format = self.format
        audioQueue.async { [weak self] in
            var buffer: AVAudioPCMBuffer?
            do {
                if let seek { try audio.seekAudio(seek) }
                let samples = audio.samples(12000)
                let count = samples.count / 2
                if count > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                   let channels = pcm.floatChannelData {
                    pcm.frameLength = AVAudioFrameCount(count)
                    for i in 0..<count {
                        channels[0][i] = samples[2 * i]
                        channels[1][i] = samples[2 * i + 1]
                    }
                    buffer = pcm
                }
            } catch {}
            let chunk = buffer
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.filling = false
                let count = Int(chunk?.frameLength ?? 0)
                self.ended = count < 12000
                if let buffer = chunk {
                    self.node.scheduleBuffer(buffer)
                    self.queued += Int64(count)
                    if !self.engine.isRunning {
                        do {
                            try self.engine.start()
                            self.node.play()
                        } catch {
                            self.hostStart = CACurrentMediaTime()
                        }
                    }
                } else if self.queued == 0 {
                    self.hostStart = CACurrentMediaTime()
                }
            }
        }
    }

    func position() -> Int64 {
        if let hostStart { return origin + Int64((CACurrentMediaTime() - hostStart) * 1000) }
        guard let last = node.lastRenderTime, let time = node.playerTime(forNodeTime: last) else { return origin }
        let played = max(0, time.sampleTime)
        if !ended && queued - played < 24000 { fill() }
        if ended && played >= queued {
            origin += queued / 48
            hostStart = CACurrentMediaTime()
            return origin
        }
        return origin + min(queued, played) / 48
    }
}
