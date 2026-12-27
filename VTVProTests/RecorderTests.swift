import AVFoundation
import Testing
@testable import VTVPro

/// Records made-up 18 fps frames with every codec and file type, then reads the movie back.
@Suite struct RecorderTests {
    static let cases = RecordingCodec.allCases.flatMap { codec in
        (codec.isProRes ? [RecordingContainer.mov] : RecordingContainer.allCases).map { (codec, $0) }
    }

    @Test(arguments: cases) func records(codec: RecordingCodec, container: RecordingContainer) async throws {
        var settings = RecordingSettings()
        settings.codec = codec
        settings.container = container
        let size = Resolution(width: 1280, height: 720)
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(container.rawValue)")
        defer { try? FileManager.default.removeItem(at: url) }

        let recorder = try Recorder(url: url, settings: settings, resolution: size, fps: 18, format: nil, audioChannels: nil)
        for frame in 0..<18 {
            recorder.append(video: try sample(size, frame: frame))
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(recorder.frames + recorder.skippedFrames == 18)
        let frames = recorder.frames
        let saved: URL = try await withCheckedThrowingContinuation { c in recorder.finish { c.resume(with: $0) } }

        let track = try #require(try await AVURLAsset(url: saved).loadTracks(withMediaType: .video).first)
        let (naturalSize, formats, scale) = try await track.load(.naturalSize, .formatDescriptions, .naturalTimeScale)
        #expect(naturalSize == CGSize(width: 1280, height: 720))
        #expect(formats.first?.mediaSubType.rawValue == codec.type.fourCC)
        #expect(scale == 90_000)
        #expect(frames > 0)
    }

    private func sample(_ size: Resolution, frame: Int) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_422YpCbCr8_yuvs,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        let image = try #require(pixels)
        CVPixelBufferLockBaseAddress(image, [])
        memset(CVPixelBufferGetBaseAddress(image), Int32(60 + frame * 5), CVPixelBufferGetDataSize(image))
        CVPixelBufferUnlockBaseAddress(image, [])
        return try CMSampleBuffer(imageBuffer: image, formatDescription: CMVideoFormatDescription(imageBuffer: image),
                                  sampleTiming: CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 18),
                                                                   presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: 18),
                                                                   decodeTimeStamp: .invalid))
    }
}

private extension AVVideoCodecType {
    var fourCC: UInt32 { rawValue.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
}
