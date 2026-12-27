import CoreVideo
import Foundation
import Testing
@testable import VTVPro

@Suite struct FrameCadenceTests {
    struct Result { var slots: [Int] = []; var filled: [Int] = []; var worstSync = 0.0 }

    /// Plays a source through a signal that samples its latest frame on every refresh.
    private func play(source: Double, signal: Double, rate: SourceRate, seconds: Double, phase: Double = 0.3,
                      lost: Set<Int> = [], still: Range<Double>? = nil) -> Result {
        var cadence = FrameCadence(rate)
        var result = Result(), shown = -1, startTime: Double?
        for refresh in 0..<Int(seconds * signal) where !lost.contains(refresh) {
            let time = Double(refresh) / signal
            let frame = Int(time * source + phase)
            var isNew = frame != shown
            shown = frame
            if let still, still.contains(time) { isNew = false }
            let place = cadence.place(at: time, isNew: isNew)
            result.filled += place.fill
            result.slots += place.fill
            if let slot = place.slot {
                startTime = startTime ?? time
                result.slots.append(slot)
                result.worstSync = max(result.worstSync, abs(time - startTime! - Double(slot) / rate.fps))
            }
        }
        return result
    }

    @Test(arguments: [30.0, 59.94, 60.0], [0.0, 0.3, 0.6, 0.95])
    func matchingRateNeedsNoFilling(signal: Double, phase: Double) {
        let result = play(source: 24_000 / 1001, signal: signal, rate: .fps23976, seconds: 600, phase: phase)
        #expect(result.filled.isEmpty)
        #expect(result.slots == Array(0..<result.slots.count))
        #expect(abs(result.slots.count - 14_386) <= 2)
        #expect(result.worstSync < 0.06)
    }

    /// The wrong setting costs a frame now and then, but sound stays in sync.
    @Test func wrongRateStaysInSync() {
        let slow = play(source: 24_000 / 1001, signal: 60, rate: .fps24, seconds: 600)
        #expect((10...16).contains(slow.filled.count) && slow.worstSync < 0.06)
        let fast = play(source: 24, signal: 60, rate: .fps23976, seconds: 600)
        #expect(fast.filled.isEmpty && fast.worstSync < 0.06)
        #expect(fast.slots == Array(0..<fast.slots.count))
    }

    @Test func lostFramesAndStillPicturesLeaveNoGaps() {
        let lost = play(source: 24, signal: 30, rate: .fps24, seconds: 20, lost: Set(200..<212))
        #expect(lost.slots == Array(0..<lost.slots.count) && !lost.filled.isEmpty)
        let still = play(source: 24, signal: 60, rate: .fps24, seconds: 20, still: 5.0..<10.0)
        #expect(still.slots == Array(0..<still.slots.count))
        #expect((115...122).contains(still.filled.count))
    }

    @Test func startsOnAStillPicture() {
        #expect(!play(source: 24, signal: 30, rate: .fps24, seconds: 2, still: 0..<2).slots.isEmpty)
    }
}

@Suite struct RepeatDetectorTests {
    @Test(arguments: [kCVPixelFormatType_422YpCbCr8_yuvs, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
    func findsRepeats(format: OSType) throws {
        var detector = RepeatDetector()
        #expect(detector.isNew(try image(format, 100)))
        #expect(!detector.isNew(try image(format, 100)))
        #expect(detector.isNew(try image(format, 101)))
    }

    /// Something as small as a mouse pointer still counts, even between the sampled rows.
    @Test func noticesSmallChanges() throws {
        var detector = RepeatDetector()
        let format = kCVPixelFormatType_422YpCbCr8_yuvs
        _ = detector.isNew(try image(format, 100))
        let same = detector.isNew(try image(format, 100))
        #expect(!same)
        let changed = try image(format, 100)
        CVPixelBufferLockBaseAddress(changed, [])
        CVPixelBufferGetBaseAddress(changed)!.storeBytes(of: 200, toByteOffset: CVPixelBufferGetBytesPerRow(changed) * 37 + 50, as: UInt8.self)
        CVPixelBufferUnlockBaseAddress(changed, [])
        let noticed = detector.isNew(changed)
        #expect(noticed)
    }

    private func image(_ format: OSType, _ value: Int32) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, format, nil, &made)
        let image = try #require(made)
        CVPixelBufferLockBaseAddress(image, [])
        if CVPixelBufferIsPlanar(image) {
            memset(CVPixelBufferGetBaseAddressOfPlane(image, 0), value, CVPixelBufferGetBytesPerRowOfPlane(image, 0) * 1080)
        } else {
            memset(CVPixelBufferGetBaseAddress(image), value, CVPixelBufferGetBytesPerRow(image) * 1080)
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        return image
    }
}

@Suite struct SourceRateTests {
    /// Runs a source through a signal and returns what's detected after `seconds`.
    private func detect(_ source: Double, in signal: Double, seconds: Double, phase: Double = 0.3) -> SourceRateDetector.Result {
        var detector = SourceRateDetector(), shown = -1
        for refresh in 0..<Int(seconds * signal) {
            let time = Double(refresh) / signal + 1000
            let frame = Int((Double(refresh) / signal * source + phase))
            detector.add(time: time, isNew: frame != shown)
            shown = frame
        }
        return detector.result
    }

    @Test(arguments: [30.0, 59.94, 60.0], [0.0, 0.3, 0.6, 0.95])
    func findsFilm(signal: Double, phase: Double) {
        #expect(detect(24_000 / 1001, in: signal, seconds: 4, phase: phase) == .rate(.fps23976))
        #expect(detect(24_000 / 1001, in: signal, seconds: 90, phase: phase) == .rate(.fps23976))
        #expect(detect(24, in: signal, seconds: 90, phase: phase) == .rate(.fps24))
        #expect(detect(25, in: signal, seconds: 4, phase: phase) == .rate(.fps25))
    }

    @Test(arguments: [0.0, 0.3, 0.6, 0.95]) func findsVideoRates(phase: Double) {
        #expect(detect(30_000 / 1001, in: 60, seconds: 4, phase: phase) == .rate(.fps2997))
        #expect(detect(30, in: 60, seconds: 60, phase: phase) == .rate(.fps30))
        #expect(detect(50, in: 60, seconds: 4, phase: phase) == .rate(.fps50))
        #expect(detect(60_000 / 1001, in: 60, seconds: 60, phase: phase) == .rate(.fps5994))
        #expect(detect(60, in: 60, seconds: 60, phase: phase) == .signal)
        #expect(detect(30, in: 30, seconds: 60, phase: phase) == .signal)
    }

    @Test func otherRatesKeepEveryFrame() {
        #expect(detect(24, in: 18, seconds: 5) == .signal)
        #expect(detect(15, in: 60, seconds: 5) == .signal)
        #expect(detect(60, in: 60, seconds: 1) == .measuring)
    }

    @Test func stillPictureKeepsTheRateAndFasterMotionChangesIt() {
        var detector = SourceRateDetector()
        var refresh = 0
        func run(_ seconds: Double, _ isNew: (Int) -> Bool) {
            for _ in 0..<Int(seconds * 60) {
                detector.add(time: Double(refresh) / 60, isNew: isNew(refresh))
                refresh += 1
            }
        }
        run(4) { [0, 2].contains($0 % 5) }
        #expect(detector.result == .rate(.fps23976))
        run(10) { _ in false }
        #expect(detector.result == .rate(.fps23976))
        run(4) { _ in true }
        #expect(detector.result == .signal)
    }

    @Test func choicesSurviveSaving() throws {
        for choice in [FrameRateChoice.source, .film(.fps23976), .signal(59.94)] {
            #expect(try JSONDecoder().decode(FrameRateChoice.self, from: JSONEncoder().encode(choice)) == choice)
        }
    }

    @Test func olderSavedSettingsStillLoad() throws {
        let old = #"{"codec":"h264","quality":"high","customMegabits":50,"container":"mp4","losslessAudio":false,"filmRate":"fps23976"}"#
        #expect(try JSONDecoder().decode(RecordingSettings.self, from: Data(old.utf8)).codec == .h264)
    }
}
