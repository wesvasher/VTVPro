import CoreVideo
import Foundation

/// Lays a source's frames on an even timeline. A signal that carries 24 fps in 30
/// or 60 repeats some frames; those are left out. Slots follow the real clock, so
/// sound stays in sync even if the source runs slightly fast or slow.
struct FrameCadence {
    /// New frames show up late by at most one frame of the signal, which is less
    /// than one source frame. Further off than this means a frame went missing.
    static let tolerance = 1.25

    let rate: SourceRate
    private var start: Double?
    private var next = 0
    private var waited = 0

    init(_ rate: SourceRate) { self.rate = rate }

    struct Placement: Equatable {
        /// Slots to fill by showing the last kept frame again.
        var fill: Range<Int>
        /// Where this frame goes. Nil when it's a repeat.
        var slot: Int?
    }

    mutating func place(at time: Double, isNew: Bool) -> Placement {
        guard let start else {
            // Start on a fresh frame, but don't wait forever for a still picture to change.
            waited += 1
            guard isNew || waited > 5 else { return Placement(fill: 0..<0) }
            self.start = time
            next = 1
            return Placement(fill: 0..<0, slot: 0)
        }
        let position = (time - start) * rate.fps
        let first = next
        while position - Double(next) > Self.tolerance { next += 1 }
        let fill = first..<next
        guard isNew, position - Double(next) >= -Self.tolerance else { return Placement(fill: fill) }
        defer { next += 1 }
        return Placement(fill: fill, slot: next)
    }
}

/// Tells new frames from repeats by comparing each one with the frame before.
struct RepeatDetector {
    /// Average difference per byte that counts as new on devices whose repeats aren't exact.
    static let threshold = 0.02
    private static let rowStep = 32
    private var previous: CVPixelBuffer?
    /// Once a device has sent an exact repeat, any difference at all means a new frame,
    /// even a moving mouse pointer.
    private var repeatsExactly = false

    mutating func isNew(_ image: CVPixelBuffer) -> Bool {
        defer { previous = image }
        guard let previous, CVPixelBufferGetWidth(previous) == CVPixelBufferGetWidth(image),
              CVPixelBufferGetHeight(previous) == CVPixelBufferGetHeight(image),
              CVPixelBufferGetPixelFormatType(previous) == CVPixelBufferGetPixelFormatType(image) else { return true }
        CVPixelBufferLockBaseAddress(previous, .readOnly)
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
            CVPixelBufferUnlockBaseAddress(previous, .readOnly)
        }
        guard let a = Rows(previous), let b = Rows(image) else { return true }
        let sampled = difference(a, b)
        if sampled > Self.threshold { return true }
        if sampled == 0, (0..<a.count).allSatisfy({ memcmp(a[$0], b[$0], a.length) == 0 }) {
            repeatsExactly = true
            return false
        }
        return repeatsExactly
    }

    /// Average difference over the sampled rows. Stops as soon as it's sure to pass the threshold,
    /// which for a new frame is almost at once.
    private func difference(_ a: Rows, _ b: Rows) -> Double {
        let rows = Array(stride(from: 0, to: a.count, by: Self.rowStep))
        let bytes = rows.count * a.length
        guard bytes > 0 else { return 0 }
        let enough = Int(Double(bytes) * Self.threshold) + 1
        var sum = 0
        for row in rows {
            let x = a[row], y = b[row]
            if memcmp(x, y, a.length) == 0 { continue }
            for i in 0..<a.length { sum &+= abs(Int(x[i]) &- Int(y[i])) }
            if sum > enough { break }
        }
        return Double(sum) / Double(bytes)
    }

    /// The picture bytes of each row, without the padding that can follow them.
    private struct Rows {
        let base: UnsafePointer<UInt8>
        let stride: Int
        let length: Int
        let count: Int

        init?(_ image: CVPixelBuffer) {
            let planar = CVPixelBufferIsPlanar(image)
            guard let start = planar ? CVPixelBufferGetBaseAddressOfPlane(image, 0) : CVPixelBufferGetBaseAddress(image) else { return nil }
            base = UnsafePointer(start.assumingMemoryBound(to: UInt8.self))
            stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(image, 0) : CVPixelBufferGetBytesPerRow(image)
            count = CVPixelBufferGetHeight(image)
            let bytesPerPixel = switch CVPixelBufferGetPixelFormatType(image) {
            case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: 1
            case kCVPixelFormatType_32BGRA: 4
            default: 2
            }
            length = min(stride, CVPixelBufferGetWidth(image) * bytesPerPixel)
        }

        subscript(row: Int) -> UnsafePointer<UInt8> { base + row * stride }
    }
}
