import CoreVideo
import Foundation
import Testing
@testable import VTVPro

@Suite struct FilmCadenceTests {
    struct Result { var slots: [Int] = []; var filled: [Int] = []; var worstSync = 0.0 }

    /// Plays a source through a signal that samples its latest frame on every refresh.
    private func play(source: Double, signal: Double, rate: FilmRate, seconds: Double, phase: Double = 0.3,
                      lost: Set<Int> = [], still: Range<Double>? = nil) -> Result {
        var cadence = FilmCadence(rate)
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

@Suite struct FilmSettingsTests {
    @Test func onlyAppliesToFastEnoughSignals() {
        var settings = RecordingSettings()
        settings.filmRate = .fps23976
        #expect(settings.effectiveFilmRate(signalFPS: 18) == nil && settings.recordedFPS(signalFPS: 18) == 18)
        #expect(settings.effectiveFilmRate(signalFPS: 30) == .fps23976)
    }

    @Test func olderSavedSettingsStillLoad() throws {
        let old = #"{"codec":"h264","quality":"high","customMegabits":50,"container":"mp4","losslessAudio":false}"#
        let settings = try JSONDecoder().decode(RecordingSettings.self, from: Data(old.utf8))
        #expect(settings.codec == .h264 && settings.filmRate == nil)
    }
}
