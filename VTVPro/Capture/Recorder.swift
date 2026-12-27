import AVFoundation

/// Writes one movie file. Used only on the engine's media queue.
final class Recorder: @unchecked Sendable {
    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private var start: CMTime?
    private var end = CMTime.zero
    private var cadence: FrameCadence?
    private let adapts: Bool
    private var overflow: [Double] = []
    private var lastKept: CMSampleBuffer?
    private(set) var skippedFrames = 0
    private(set) var frames = 0
    /// Slots filled by showing the frame before again, because no new one came.
    private(set) var filledFrames = 0

    var seconds: Double { start.map { (end - $0).seconds } ?? 0 }
    var error: Error? { writer.status == .failed ? writer.error : nil }

    /// With a `rate`, repeats are left out and frames are evenly spaced at it. `adapts` lets the
    /// recording go back to every frame if the source turns out to be faster.
    init(url: URL, settings: RecordingSettings, resolution: Resolution, fps: Double, rate: SourceRate? = nil, adapts: Bool = false,
         format: CMFormatDescription?, audioChannels: Int?) throws {
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: settings.effectiveContainer.fileType)
        self.adapts = adapts
        cadence = rate.map(FrameCadence.init)
        let output = settings.videoOutput(resolution, fps: rate?.fps ?? fps)
        guard writer.canApply(outputSettings: output, forMediaType: .video) else { throw CaptureError.unsupportedCodec }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: output, sourceFormatHint: format)
        video.expectsMediaDataInRealTime = true
        // The default of 600 can't express 18 or 59.94 fps evenly.
        video.mediaTimeScale = rate == nil ? 90_000 : SourceRate.timescale
        writer.add(video)
        if let audioChannels {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings.audioOutput(channels: audioChannels))
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        if settings.effectiveContainer == .mov {
            // Keeps the movie playable up to the last few seconds after a crash or power cut.
            writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        }
        guard writer.startWriting() else { throw writer.error ?? CaptureError.unsupportedCodec }
    }

    /// `isNew` is false when the picture repeats the one before. Only used with a rate.
    func append(video buffer: CMSampleBuffer, isNew: Bool = true) {
        guard writer.status == .writing else { return }
        let now = buffer.presentationTimeStamp
        guard let rate = cadence?.rate, let place = cadence?.place(at: now.seconds, isNew: isNew) else {
            // Just after switching to every frame, the last slot can sit slightly ahead of the clock.
            if start == nil || now > end { write(buffer) }
            return
        }
        for slot in place.fill {
            if let lastKept, let copy = retimed(lastKept, to: slot, rate) { write(copy); filledFrames += 1 }
        }
        if let slot = place.slot, let copy = retimed(buffer, to: slot, rate) {
            write(copy)
            lastKept = buffer
        } else if adapts, isNew, start != nil {
            // One new frame without a slot is clock drift. Several in a second means the source sped up.
            overflow = overflow.filter { $0 > now.seconds - 1 } + [now.seconds]
            if overflow.count >= 4 {
                cadence = nil
                lastKept = nil
            }
        }
    }

    private func retimed(_ buffer: CMSampleBuffer, to slot: Int, _ rate: SourceRate) -> CMSampleBuffer? {
        let base = start ?? CMTimeConvertScale(buffer.presentationTimeStamp, timescale: SourceRate.timescale, method: .default)
        let time = base + CMTime(value: Int64(slot) * rate.ticks, timescale: SourceRate.timescale)
        let timing = CMSampleTimingInfo(duration: CMTime(value: rate.ticks, timescale: SourceRate.timescale),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        return try? CMSampleBuffer(copying: buffer, withNewTiming: [timing])
    }

    private func write(_ buffer: CMSampleBuffer) {
        let time = buffer.presentationTimeStamp
        if start == nil {
            writer.startSession(atSourceTime: time)
            start = time
        }
        guard video.isReadyForMoreMediaData else { skippedFrames += 1; return }
        if video.append(buffer) {
            frames += 1
            end = time
        }
    }

    func append(audio buffer: CMSampleBuffer) {
        guard writer.status == .writing, let start, let audio, buffer.presentationTimeStamp >= start,
              audio.isReadyForMoreMediaData else { return }
        audio.append(buffer)
    }

    func finish(_ completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        guard writer.status == .writing, start != nil else {
            let error = writer.error ?? CaptureError.noFrames
            if writer.status == .writing { writer.cancelWriting() }
            completion(.failure(error))
            return
        }
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [self] in
            completion(writer.status == .completed ? .success(url) : .failure(writer.error ?? CaptureError.noFrames))
        }
    }
}

enum CaptureError: LocalizedError {
    case unsupportedCodec, noFrames, cannotUse(String), modeUnavailable

    var errorDescription: String? {
        switch self {
        case .unsupportedCodec: "This Mac can’t record with that codec at this size."
        case .noFrames: "No video arrived from the device, so nothing was recorded."
        case .cannotUse(let name): "VTVPro can’t open \(name). Another app may be using it."
        case .modeUnavailable: "The device no longer offers that video mode."
        }
    }
}
