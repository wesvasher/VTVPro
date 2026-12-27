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

        let asset = AVURLAsset(url: saved)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let (naturalSize, formats, scale) = try await track.load(.naturalSize, .formatDescriptions, .naturalTimeScale)
        #expect(naturalSize == CGSize(width: 1280, height: 720))
        #expect(formats.first?.mediaSubType.rawValue == codec.type.fourCC)
        #expect(scale == 90_000)
        #expect(frames > 0)

        // The picture itself survives: frames were made 5 levels brighter each time.
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output)
        reader.startReading()
        var levels: [Int] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let image = buffer.imageBuffer else { continue }
            CVPixelBufferLockBaseAddress(image, .readOnly)
            let middle = CVPixelBufferGetBaseAddressOfPlane(image, 0)! + CVPixelBufferGetBytesPerRowOfPlane(image, 0) * 360 + 640
            levels.append(Int(middle.load(as: UInt8.self)))
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
        }
        #expect(levels.count == frames)
        #expect(abs((levels.first ?? 0) - 60) <= 6 && abs((levels.last ?? 0) - 145) <= 6, "\(levels)")
    }

    /// 24 fps carried in 60: frames show for two and three refreshes in turn.
    @Test(arguments: SourceRate.film) func filmRateIsEven(rate: SourceRate) async throws {
        let settings = RecordingSettings()
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = try Recorder(url: url, settings: settings, resolution: Resolution(width: 1280, height: 720), fps: 60, rate: rate, format: nil, audioChannels: nil)
        for refresh in 0..<60 {
            let isNew = [0, 2].contains(refresh % 5)
            recorder.append(video: try sample(Resolution(width: 1280, height: 720), frame: refresh, fps: 60), isNew: isNew)
            try await Task.sleep(for: .milliseconds(8))
        }
        #expect(recorder.frames == 24 && recorder.filledFrames == 0 && recorder.skippedFrames == 0)
        let saved: URL = try await withCheckedThrowingContinuation { c in recorder.finish { c.resume(with: $0) } }

        let asset = AVURLAsset(url: saved)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output)
        reader.startReading()
        var times: [CMTime] = []
        while let buffer = output.copyNextSampleBuffer() { if buffer.imageBuffer != nil { times.append(buffer.presentationTimeStamp) } }
        #expect(times.count == 24)
        let frame = CMTime(value: rate.ticks, timescale: SourceRate.timescale)
        #expect(zip(times.dropFirst(), times).allSatisfy { $0 - $1 == frame })
    }

    /// A source that jumps from 24 to 60 fps mid-recording keeps its extra frames.
    @Test func adaptsWhenTheSourceSpeedsUp() async throws {
        let size = Resolution(width: 640, height: 360)
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = try Recorder(url: url, settings: RecordingSettings(), resolution: size, fps: 60, rate: .fps24, adapts: true,
                                    format: nil, audioChannels: nil)
        for refresh in 0..<120 {
            let isNew = refresh >= 60 || [0, 2].contains(refresh % 5)
            recorder.append(video: try sample(size, frame: refresh, fps: 60), isNew: isNew)
            try await Task.sleep(for: .milliseconds(8))
        }
        #expect(recorder.frames >= 24 + 60 - 8 && recorder.error == nil)
        _ = try await withCheckedThrowingContinuation { c in recorder.finish { c.resume(with: $0) } }
    }

    private func sample(_ size: Resolution, frame: Int, fps: CMTimeScale = 18) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_422YpCbCr8_yuvs,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        let image = try #require(pixels)
        CVPixelBufferLockBaseAddress(image, [])
        memset(CVPixelBufferGetBaseAddress(image), Int32(60 + frame * 5), CVPixelBufferGetDataSize(image))
        CVPixelBufferUnlockBaseAddress(image, [])
        return try CMSampleBuffer(imageBuffer: image, formatDescription: CMVideoFormatDescription(imageBuffer: image),
                                  sampleTiming: CMSampleTimingInfo(duration: CMTime(value: 1, timescale: fps),
                                                                   presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: fps),
                                                                   decodeTimeStamp: .invalid))
    }
}

private extension AVVideoCodecType {
    var fourCC: UInt32 { rawValue.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
}
