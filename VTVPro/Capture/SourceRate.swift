import Foundation

/// A standard frame rate a source can run at.
struct SourceRate: Hashable, Codable, Sendable, Identifiable {
    /// Every rate below has a whole number of ticks at this timescale.
    static let timescale: Int32 = 120_000
    let ticks: Int64

    var id: Int64 { ticks }
    var fps: Double { Double(Self.timescale) / Double(ticks) }
    var label: String {
        fps == fps.rounded() ? "\(Int(fps)) fps" : String(format: ticks == 5005 ? "%.3f fps" : "%.2f fps", fps)
    }

    static let fps23976 = SourceRate(ticks: 5005), fps24 = SourceRate(ticks: 5000), fps25 = SourceRate(ticks: 4800)
    static let fps2997 = SourceRate(ticks: 4004), fps30 = SourceRate(ticks: 4000), fps50 = SourceRate(ticks: 2400)
    static let fps5994 = SourceRate(ticks: 2002), fps60 = SourceRate(ticks: 2000)

    /// Rates too close to tell apart quickly, most common first.
    static let families: [[SourceRate]] = [[fps23976, fps24], [fps25], [fps2997, fps30], [fps50], [fps5994, fps60]]
    static let film = [fps23976, fps24]
    /// Below this a signal can't hold every film frame, so there's nothing to recover.
    static func carriesFilm(_ signalFPS: Double) -> Bool { signalFPS >= 29 }
}

/// What the frame rate menu is set to.
enum FrameRateChoice: Hashable, Codable, Sendable {
    /// Capture at the device's fastest rate and record whatever the source runs at.
    case source
    /// Capture at the fastest rate and record at a known film rate.
    case film(SourceRate)
    /// Record every frame the device sends at this rate.
    case signal(Double)
}

/// Works out a source's frame rate from which frames are new and which are repeats.
/// Capture devices don't report it; they repeat or drop frames to fit their own rate.
struct SourceRateDetector {
    enum Result: Equatable, Sendable {
        case measuring
        /// Every frame counts: the source is as fast as the signal, or no standard rate fits.
        case signal
        case rate(SourceRate)
    }

    private(set) var result = Result.measuring
    private var recent: [(time: Double, isNew: Bool)] = []

    // A long unbroken run separates 23.976 from 24, which differ by one frame in 1,000.
    private var family: [SourceRate] = []
    private var runStart = 0.0
    private var runLast = 0.0
    private var runCount = 0
    private var early: [Double] = []
    private var late: [Double] = []
    private var confirmed: SourceRate?

    private var signal = 0.0
    private var lastFrame: Double?
    private var lastAnalysis = -Double.infinity

    mutating func add(time: Double, isNew: Bool) {
        // Nothing came before the first frame, so it can't be known to be new.
        let isNew = isNew && lastFrame != nil
        if let lastFrame, signal > 0, time - lastFrame > 1.5 / signal { runCount = 0 } // The device lost a frame.
        lastFrame = time
        recent.append((time, isNew))
        if isNew, !family.isEmpty { extendRun(time) }
        if time - lastAnalysis >= 0.1 {
            lastAnalysis = time
            analyze(time)
        }
    }

    private mutating func analyze(_ time: Double) {
        recent.removeSubrange(..<(recent.firstIndex { $0.time >= time - 3 } ?? 0))
        let span = time - recent[0].time
        guard span >= 2 else { return }
        signal = Double(recent.count - 1) / span
        let new = recent.filter(\.isNew).map(\.time)
        // Shorter stretches can't tell 24 from 25. A still picture says nothing at all, so keep what's known.
        guard let first = new.first, let last = new.last, last - first >= 2.4 else {
            if result == .measuring, span >= 2.8 { result = .signal }
            return
        }
        let average = Double(new.count - 1) / (last - first)
        let steps = zip(new.dropFirst(), new).map { (($0 - $1) * signal).rounded() }
        let isEven = steps.max()! - steps.min()! <= 1
        guard isEven, let match = Self.family(near: average) else {
            // Slower or uneven motion loses nothing at the current rate. Faster motion would.
            if case .rate(let current) = result, average < current.fps * 1.1 { return }
            result = .signal
            return
        }
        if match != family {
            family = match
            confirmed = nil
            runCount = 0
        }
        let fillsSignal = average > signal * 0.97
        if let rate = confirmed ?? (fillsSignal ? nil : family[0]) {
            result = abs(rate.fps - signal) < signal * 0.0002 ? .signal : .rate(rate)
        } else {
            result = .signal
        }
    }

    private static func family(near fps: Double) -> [SourceRate]? {
        let best = SourceRate.families.min { abs($0[0].fps - fps) < abs($1[0].fps - fps) }!
        return abs(best[0].fps - fps) < best[0].fps * 0.02 ? best : nil
    }

    /// At the right rate, new frames never arrive more than one signal frame apart from
    /// their schedule. At the wrong one they slowly drift past that.
    private mutating func extendRun(_ time: Double) {
        if runCount > 0, time - runLast > (1 / family[0].fps + 1 / signal) * 1.05 { runCount = 0 }
        if runCount == 0 {
            runStart = time
            early = family.map { _ in 0 }
            late = early
        }
        for (i, rate) in family.enumerated() {
            let offset = time - runStart - Double(runCount) / rate.fps
            early[i] = min(early[i], offset)
            late[i] = max(late[i], offset)
        }
        runLast = time
        runCount += 1
        let limit = 1.05 / signal + 0.001
        let fits = family.indices.filter { late[$0] - early[$0] <= limit }
        if fits.isEmpty { runCount = 0 } else if fits.count == 1 { confirmed = family[fits[0]] }
    }
}
