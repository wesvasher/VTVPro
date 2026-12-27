import AVFoundation

enum RecordingCodec: String, CaseIterable, Codable, Sendable, Identifiable {
    case hevc, h264, proRes422, proRes422LT, proRes422Proxy

    var id: Self { self }

    var label: String {
        switch self {
        case .hevc: "HEVC (H.265)"
        case .h264: "H.264"
        case .proRes422: "ProRes 422"
        case .proRes422LT: "ProRes 422 LT"
        case .proRes422Proxy: "ProRes 422 Proxy"
        }
    }

    var type: AVVideoCodecType {
        switch self {
        case .hevc: .hevc
        case .h264: .h264
        case .proRes422: .proRes422
        case .proRes422LT: .proRes422LT
        case .proRes422Proxy: .proRes422Proxy
        }
    }

    var isProRes: Bool { self != .hevc && self != .h264 }
}

enum RecordingQuality: String, CaseIterable, Codable, Sendable, Identifiable {
    case standard, high, maximum, custom
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

enum RecordingContainer: String, CaseIterable, Codable, Sendable, Identifiable {
    case mov, mp4
    var id: Self { self }
    var label: String { self == .mov ? "QuickTime (.mov)" : "MPEG-4 (.mp4)" }
    var fileType: AVFileType { self == .mov ? .mov : .mp4 }
}

struct RecordingSettings: Codable, Equatable, Sendable {
    var codec = RecordingCodec.hevc
    var quality = RecordingQuality.high
    var customMegabits = 50.0
    var container = RecordingContainer.mov
    var losslessAudio = false
    /// Keep only the source's real film frames. Optional so older saved settings still load.
    var filmRate: FilmRate?

    /// ProRes only goes in QuickTime files.
    var effectiveContainer: RecordingContainer { codec.isProRes ? .mov : container }
    var effectiveLosslessAudio: Bool { losslessAudio && effectiveContainer == .mov }

    /// The film rate, if the signal is fast enough to carry it.
    func effectiveFilmRate(signalFPS: Double) -> FilmRate? { FilmRate.isAvailable(at: signalFPS) ? filmRate : nil }
    func recordedFPS(signalFPS: Double) -> Double { effectiveFilmRate(signalFPS: signalFPS)?.fps ?? signalFPS }

    /// Video bits per second. Exact for HEVC and H.264's target, an estimate for ProRes.
    func bitRate(_ resolution: Resolution, fps: Double) -> Int {
        let pixels = Double(resolution.width * resolution.height) * fps
        let bitsPerPixel: Double
        switch codec {
        case .proRes422: bitsPerPixel = 2.36
        case .proRes422LT: bitsPerPixel = 1.64
        case .proRes422Proxy: bitsPerPixel = 0.72
        case .hevc, .h264:
            if quality == .custom { return Int(customMegabits * 1_000_000) }
            let base = quality == .standard ? 0.1 : quality == .high ? 0.2 : 0.4
            bitsPerPixel = codec == .h264 ? base * 1.6 : base
        }
        return Int(pixels * bitsPerPixel)
    }

    func videoOutput(_ resolution: Resolution, fps: Double) -> [String: Any] {
        var output: [String: Any] = [
            AVVideoCodecKey: codec.type,
            AVVideoWidthKey: resolution.width,
            AVVideoHeightKey: resolution.height,
        ]
        if !codec.isProRes {
            output[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: bitRate(resolution, fps: fps),
                AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()),
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoAllowFrameReorderingKey: true,
            ] as [String: Any]
        }
        return output
    }

    func audioOutput(channels: Int) -> [String: Any] {
        let channels = min(max(channels, 1), 2)
        if effectiveLosslessAudio {
            return [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels,
                    AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false]
        }
        return [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 128_000 * channels]
    }

    static func fileName(prefix: String = "VTVPro", date: Date, extension ext: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "\(prefix) \(formatter.string(from: date)).\(ext)"
    }
}
