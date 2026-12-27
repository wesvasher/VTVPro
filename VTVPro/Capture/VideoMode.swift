import AVFoundation

struct Resolution: Hashable, Codable, Sendable, Comparable {
    var width: Int
    var height: Int

    static func < (a: Self, b: Self) -> Bool {
        (a.width * a.height, a.width) < (b.width * b.height, b.width)
    }

    var label: String {
        let name: String? = switch (width, height) {
        case (3840, 2160): "4K UHD"
        case (4096, 2160): "4K DCI"
        case (2560, 1440): "1440p"
        case (1920, 1080): "1080p"
        case (1280, 720): "720p"
        default: nil
        }
        return "\(width) × \(height)" + (name.map { " (\($0))" } ?? "")
    }
}

/// One thing a device can deliver: a size, a pixel layout and a frame rate.
struct VideoMode: Hashable, Codable, Sendable {
    var resolution: Resolution
    var pixelFormat: UInt32
    var fps: Double

    var pixelFormatLabel: String { Self.label(pixelFormat: pixelFormat) }

    static func label(pixelFormat: UInt32) -> String {
        switch pixelFormat {
        case kCVPixelFormatType_422YpCbCr8, kCVPixelFormatType_422YpCbCr8_yuvs: "4:2:2 uncompressed"
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: "4:2:0"
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange: "4:2:0 10-bit"
        case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10: "4:2:2 10-bit"
        case kCVPixelFormatType_32BGRA: "RGB"
        default: fourCC(pixelFormat)
        }
    }

    static func fourCC(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }

    static func fpsLabel(_ fps: Double) -> String {
        fps.rounded() == fps ? "\(Int(fps)) fps" : String(format: "%.2f fps", fps)
    }

    static func is422(_ format: UInt32) -> Bool {
        [kCVPixelFormatType_422YpCbCr8, kCVPixelFormatType_422YpCbCr8_yuvs, kCVPixelFormatType_422YpCbCr10,
         kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange].contains(format)
    }

    /// Frame rates to offer for a range: the ends, plus the usual ones between.
    static func rates(from low: Double, to high: Double) -> [Double] {
        let low = tidy(low), high = tidy(high)
        let usual: [Double] = [10, 15, 24, 25, 30, 50, 60, 120]
        return Array(Set([high] + usual.filter { $0 >= low && $0 <= high })).sorted(by: >)
    }

    /// Devices report 1e7-based intervals, so 30 fps arrives as 30.00003.
    static func tidy(_ fps: Double) -> Double {
        abs(fps - fps.rounded()) < 0.005 ? fps.rounded() : (fps * 100).rounded() / 100
    }
}

extension [VideoMode] {
    var resolutions: [Resolution] { Array<Resolution>(Set(map(\.resolution))).sorted(by: >) }

    func rates(at resolution: Resolution) -> [Double] {
        Array<Double>(Set(filter { $0.resolution == resolution }.map(\.fps))).sorted(by: >)
    }

    func pixelFormats(at resolution: Resolution, fps: Double) -> [UInt32] {
        filter { $0.resolution == resolution && $0.fps == fps }.map(\.pixelFormat)
    }

    /// The biggest picture, then the highest rate, then the most color detail.
    var best: VideoMode? {
        self.max { a, b in
            if a.resolution != b.resolution { return a.resolution < b.resolution }
            if a.fps != b.fps { return a.fps < b.fps }
            return !VideoMode.is422(a.pixelFormat) && VideoMode.is422(b.pixelFormat)
        }
    }

    /// The closest mode to what's asked for, keeping resolution, then rate, then format.
    func closest(_ resolution: Resolution, fps: Double, pixelFormat: UInt32) -> VideoMode? {
        let sized = filter { $0.resolution == resolution }
        guard let rate = sized.map(\.fps).min(by: { abs($0 - fps) < abs($1 - fps) }) else { return best }
        let rated = sized.filter { $0.fps == rate }
        return rated.first { $0.pixelFormat == pixelFormat } ?? rated.best
    }
}

extension AVCaptureDevice {
    var videoModes: [VideoMode] {
        var seen = Set<VideoMode>()
        return formats.flatMap { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let type = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            return format.videoSupportedFrameRateRanges.flatMap { range in
                VideoMode.rates(from: range.minFrameRate, to: range.maxFrameRate).map {
                    VideoMode(resolution: Resolution(width: Int(size.width), height: Int(size.height)), pixelFormat: type, fps: $0)
                }
            }
        }.filter { seen.insert($0).inserted }
    }

    /// The device format and exact frame duration for a mode.
    func match(_ mode: VideoMode) -> (format: Format, duration: CMTime)? {
        for format in formats {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard Int(size.width) == mode.resolution.width, Int(size.height) == mode.resolution.height,
                  CMFormatDescriptionGetMediaSubType(format.formatDescription) == mode.pixelFormat else { continue }
            for range in format.videoSupportedFrameRateRanges
            where mode.fps >= range.minFrameRate - 0.01 && mode.fps <= range.maxFrameRate + 0.01 {
                // Fixed-rate modes only accept the duration the device itself reports.
                if abs(mode.fps - range.maxFrameRate) < 0.01 { return (format, range.minFrameDuration) }
                if abs(mode.fps - range.minFrameRate) < 0.01 { return (format, range.maxFrameDuration) }
                return (format, CMTime(value: 1000, timescale: CMTimeScale(mode.fps * 1000)))
            }
        }
        return nil
    }
}
