import LibAss
import CoreGraphics
import UIKit

final class LibAssRenderer {
    private let library: OpaquePointer
    private let renderer: OpaquePointer
    private var track: UnsafeMutablePointer<ASS_Track>?
    private var cachedImage: CGImage?
    private var width = 0
    private var height = 0

    init?(frameWidth: Int, frameHeight: Int) {
        guard let library = ass_library_init() else { return nil }
        guard let renderer = ass_renderer_init(library) else {
            ass_library_done(library)
            return nil
        }
        self.library = library
        self.renderer = renderer
        updateFrameSize(width: frameWidth, height: frameHeight)
        refreshFonts()
    }

    func refreshFonts() {
        ass_set_fonts(renderer, nil, "Helvetica", Int32(ASS_FONTPROVIDER_CORETEXT.rawValue), nil, 1)
    }

    deinit {
        if let track { ass_free_track(track) }
        ass_renderer_done(renderer)
        ass_library_done(library)
    }

    @discardableResult
    func loadScript(_ assContent: String) -> Bool {
        var bytes = Array(assContent.utf8CString)
        let length = bytes.count - 1
        guard let newTrack = ass_read_memory(library, &bytes, length, nil) else {
            return false
        }
        if let track { ass_free_track(track) }
        track = newTrack
        return true
    }

    func updateFrameSize(width: Int, height: Int) {
        guard width > 0, height > 0, width != self.width || height != self.height else {
            return
        }
        self.width = width
        self.height = height
        ass_set_frame_size(renderer, Int32(width), Int32(height))
        ass_set_storage_size(renderer, Int32(width), Int32(height))
        cachedImage = nil
    }

    func renderFrame(atMs timeMs: Int64) -> (image: CGImage?, changed: Bool) {
        guard let track else { return (nil, false) }
        var detectChange: Int32 = 0
        let first = ass_render_frame(renderer, track, timeMs, &detectChange)
        if detectChange == 0 {
            return (cachedImage, false)
        }
        cachedImage = first.flatMap { composite($0) }
        return (cachedImage, true)
    }

    private func composite(_ first: UnsafeMutablePointer<ASS_Image>) -> CGImage? {
        let rowBytes = width * 4
        var pixels = Data(count: rowBytes * height)
        pixels.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            let rgba = buffer.bindMemory(to: UInt8.self)
            var node: UnsafeMutablePointer<ASS_Image>? = first
            while let current = node {
                let image = current.pointee
                node = image.next
                guard let bitmap = image.bitmap else { continue }

                let left = Int(image.dst_x)
                let top = Int(image.dst_y)
                let x0 = max(0, -left)
                let y0 = max(0, -top)
                let x1 = min(Int(image.w), width - left)
                let y1 = min(Int(image.h), height - top)
                guard x0 < x1, y0 < y1 else { continue }

                let red = Int(image.color >> 24)
                let green = Int((image.color >> 16) & 255)
                let blue = Int((image.color >> 8) & 255)
                let opacity = 255 - Int(image.color & 255)
                for y in y0..<y1 {
                    let sourceRow = y * Int(image.stride)
                    let targetRow = (top + y) * rowBytes
                    for x in x0..<x1 {
                        let alpha = opacity * Int(bitmap[sourceRow + x]) / 255
                        if alpha == 0 { continue }
                        let inverse = 255 - alpha
                        let i = targetRow + (left + x) * 4
                        rgba[i] = UInt8((red * alpha + Int(rgba[i]) * inverse) / 255)
                        rgba[i + 1] = UInt8((green * alpha + Int(rgba[i + 1]) * inverse) / 255)
                        rgba[i + 2] = UInt8((blue * alpha + Int(rgba[i + 2]) * inverse) / 255)
                        rgba[i + 3] = UInt8(alpha + Int(rgba[i + 3]) * inverse / 255)
                    }
                }
            }
        }

        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    static let sampleASS = #"""
    [Script Info]
    ScriptType: v4.00+
    PlayResX: 1280
    PlayResY: 720
    ScaledBorderAndShadow: yes

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Helvetica,54,&H00FFFFFF,&H000000FF,&H00101520,&H80000000,-1,0,0,0,100,100,0,0,1,4,3,2,48,48,48,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:00.00,0:00:03.00,Default,,0,0,0,,Şehir uyanırken yola çıktık.
    Dialogue: 0,0:00:03.00,0:00:06.00,Default,,0,0,0,,{\an8}İstanbul · 06.30
    Dialogue: 0,0:00:06.00,0:00:09.00,Default,,0,0,0,,{\pos(640,360)\fad(400,400)}İlk ışık
    Dialogue: 0,0:00:09.00,0:00:12.00,Default,,0,0,0,,{\i1\b1\c&H00D4FF&}Güneş doğuyor!
    Dialogue: 0,0:00:12.00,0:00:15.00,Default,,0,0,0,,{\an5\t(0,2000,\fscx120\fscy120)}Yeni bir gün
    """#
}
