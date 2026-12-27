import CoreVideo
import Foundation

/// The frame rate a film-style source really runs at, inside a faster signal.
enum FilmRate: String, CaseIterable, Codable, Sendable, Identifiable {
    case fps23976, fps24

    var id: Self { self }
    var label: String { self == .fps23976 ? "23.976 fps" : "24 fps" }
    /// Both durations are exact at a timescale of 24,000.
    var frameTicks: Int64 { self == .fps23976 ? 1001 : 1000 }
    var fps: Double { Double(Self.timescale) / Double(frameTicks) }

    static let timescale: Int32 = 24_000
    /// Below this the signal can't hold every film frame, so there's nothing to recover.
    static func isAvailable(at fps: Double) -> Bool { fps >= 29 }
}

/// Lays film frames on an even timeline. A signal that carries 24 fps in 30 or
/// 60 repeats some frames; those are left out. Slots follow the real clock, so
/// sound stays in sync even if the source runs slightly fast or slow.
struct FilmCadence {
    /// New frames show up late by at most one frame of the signal, which is less
    /// than one film frame. Further off than this means a frame went missing.
    static let tolerance = 1.25

    let rate: FilmRate
    private var start: Double?
    private var next = 0
    private var waited = 0

    init(_ rate: FilmRate) { self.rate = rate }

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

/// Tells new frames from repeats by comparing a sample of rows with the frame before.
struct RepeatDetector {
    /// Average difference per byte. Repeats are identical, or nearly so after USB compression.
    static let threshold = 0.02
    private static let rowStep = 32
    private var previous: [UInt8] = []
    private var current: [UInt8] = []

    mutating func isNew(_ image: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let planar = CVPixelBufferIsPlanar(image)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(image, 0) : CVPixelBufferGetBaseAddress(image) else { return true }
        let rowBytes = planar ? CVPixelBufferGetBytesPerRowOfPlane(image, 0) : CVPixelBufferGetBytesPerRow(image)
        current.removeAll(keepingCapacity: true)
        for row in stride(from: 0, to: CVPixelBufferGetHeight(image), by: Self.rowStep) {
            current.append(contentsOf: UnsafeRawBufferPointer(start: base + row * rowBytes, count: rowBytes))
        }
        defer { swap(&previous, &current) }
        guard previous.count == current.count, !current.isEmpty else { return true }
        return Self.difference(previous, current) > Self.threshold
    }

    private static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let total = a.withUnsafeBytes { a in
            b.withUnsafeBytes { b in
                if memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0 { return 0 }
                var sum = 0
                for i in 0..<a.count { sum &+= abs(Int(a[i]) &- Int(b[i])) }
                return sum
            }
        }
        return Double(total) / Double(a.count)
    }
}
