import AVFoundation

/// Writes one movie file. Used only on the engine's media queue.
final class Recorder: @unchecked Sendable {
    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private var start: CMTime?
    private var end = CMTime.zero
    private var cadence: FilmCadence?
    private var lastKept: CMSampleBuffer?
    private(set) var skippedFrames = 0
    private(set) var frames = 0
    /// Film slots filled by showing the frame before again, because no new one came.
    private(set) var filledFrames = 0

    var seconds: Double { start.map { (end - $0).seconds } ?? 0 }
    var error: Error? { writer.status == .failed ? writer.error : nil }

    init(url: URL, settings: RecordingSettings, resolution: Resolution, fps: Double,
         format: CMFormatDescription?, audioChannels: Int?) throws {
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: settings.effectiveContainer.fileType)
        let film = settings.effectiveFilmRate(signalFPS: fps)
        cadence = film.map(FilmCadence.init)
        let output = settings.videoOutput(resolution, fps: settings.recordedFPS(signalFPS: fps))
        guard writer.canApply(outputSettings: output, forMediaType: .video) else { throw CaptureError.unsupportedCodec }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: output, sourceFormatHint: format)
        video.expectsMediaDataInRealTime = true
        // The default of 600 can't express 18 or 59.94 fps evenly.
        video.mediaTimeScale = film == nil ? 90_000 : FilmRate.timescale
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

    /// `isNew` is false when the picture repeats the one before. Only film rates use it.
    func append(video buffer: CMSampleBuffer, isNew: Bool = true) {
        guard writer.status == .writing else { return }
        guard let rate = cadence?.rate, let place = cadence?.place(at: buffer.presentationTimeStamp.seconds, isNew: isNew) else {
            write(buffer)
            return
        }
        for slot in place.fill {
            if let lastKept, let copy = retimed(lastKept, to: slot, rate) { write(copy); filledFrames += 1 }
        }
        if let slot = place.slot, let copy = retimed(buffer, to: slot, rate) {
            write(copy)
            lastKept = buffer
        }
    }

    private func retimed(_ buffer: CMSampleBuffer, to slot: Int, _ rate: FilmRate) -> CMSampleBuffer? {
        let base = start ?? CMTimeConvertScale(buffer.presentationTimeStamp, timescale: FilmRate.timescale, method: .default)
        let time = base + CMTime(value: Int64(slot) * rate.frameTicks, timescale: FilmRate.timescale)
        let timing = CMSampleTimingInfo(duration: CMTime(value: rate.frameTicks, timescale: FilmRate.timescale),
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
