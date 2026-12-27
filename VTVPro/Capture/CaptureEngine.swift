import AVFoundation
import CoreImage
import os

struct CaptureConfiguration: Equatable, Sendable {
    var videoID: String?
    var mode: VideoMode?
    var audioID: String?
}

/// What the running capture is doing, sampled by the UI.
struct CaptureStatus: Equatable, Sendable {
    var resolution: Resolution?
    var pixelFormat: UInt32 = 0
    var fps = 0.0
    /// The rate the source really runs at, worked out from the frames.
    var source = SourceRateDetector.Result.measuring
    var droppedFrames = 0
    /// Per channel, in dBFS.
    var audioLevels: [Float] = []
    var recordedSeconds = 0.0
    var writerError: String?

    /// Silence arrives as minus infinity, which can't be shown as a number.
    static func level(_ decibels: Float) -> Float { decibels.isFinite ? min(max(decibels, -100), 0) : -100 }
}

/// Owns the capture session. Setup runs on `sessionQueue`, frames arrive on `mediaQueue`.
final class CaptureEngine: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.wesvasher.vtvpro.session")
    private let mediaQueue = DispatchQueue(label: "com.wesvasher.vtvpro.media", qos: .userInteractive)
    private let status = OSAllocatedUnfairLock(initialState: CaptureStatus())

    // sessionQueue
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let monitor = AVCaptureAudioPreviewOutput()

    // mediaQueue
    private var recorder: Recorder?
    private var pending: (url: URL, settings: RecordingSettings, fps: Double, choice: FrameRateChoice, hasAudio: Bool)?
    private var frameTimes: [Double] = []
    private var repeats = RepeatDetector()
    private var sourceRate = SourceRateDetector()
    private var audioChannels: Int?
    private var dropBase = 0
    private var snapshot: (@Sendable (CGImage?) -> Void)?
    private let imageContext = CIContext()

    override init() {
        super.init()
        videoOutput.alwaysDiscardsLateVideoFrames = false
        videoOutput.setSampleBufferDelegate(self, queue: mediaQueue)
        audioOutput.setSampleBufferDelegate(self, queue: mediaQueue)
        monitor.volume = 0
    }

    var currentStatus: CaptureStatus { status.withLock { $0 } }

    // MARK: Session

    func apply(_ configuration: CaptureConfiguration) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                continuation.resume(with: Result { try configure(configuration) })
            }
        }
    }

    private func configure(_ configuration: CaptureConfiguration) throws {
        if session.isRunning { session.stopRunning() }
        mediaQueue.sync {
            frameTimes = []
            repeats = RepeatDetector()
            sourceRate = SourceRateDetector()
            audioChannels = nil
        }
        status.withLock { $0 = CaptureStatus() }

        session.beginConfiguration()
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }
        videoInput = nil
        audioInput = nil
        var failure: Error?
        if let id = configuration.videoID, let device = AVCaptureDevice(uniqueID: id) {
            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input), session.canAddOutput(videoOutput) else { throw CaptureError.cannotUse(device.localizedName) }
                session.addInput(input)
                session.addOutput(videoOutput)
                videoInput = input
            } catch { failure = error }
        }
        if let id = configuration.audioID, let device = AVCaptureDevice(uniqueID: id) {
            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else { throw CaptureError.cannotUse(device.localizedName) }
                session.addInput(input)
                if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
                if session.canAddOutput(monitor) { session.addOutput(monitor) }
                audioInput = input
            } catch { failure = failure ?? error }
        }
        session.commitConfiguration()

        guard let device = videoInput?.device else {
            if audioInput != nil { session.startRunning() }
            if let failure { throw failure }
            return
        }
        if let mode = configuration.mode {
            guard let match = device.match(mode) else { throw CaptureError.modeUnavailable }
            // The session picks its own format as it starts unless the device is still locked.
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.activeFormat = match.format
            device.activeVideoMinFrameDuration = match.duration
            device.activeVideoMaxFrameDuration = match.duration
            // Hand over the device's own pixels at full size; no scaling or conversion.
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: videoOutput.availableVideoPixelFormatTypes.contains(mode.pixelFormat)
                    ? mode.pixelFormat : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: mode.resolution.width,
                kCVPixelBufferHeightKey as String: mode.resolution.height,
            ]
            session.startRunning()
        } else {
            session.startRunning()
        }
        if let failure { throw failure }
    }

    func setMonitorVolume(_ volume: Float) {
        sessionQueue.async { [self] in monitor.volume = volume }
    }

    // MARK: Recording

    func startRecording(to url: URL, settings: RecordingSettings, fps: Double, choice: FrameRateChoice, hasAudio: Bool) {
        mediaQueue.async { [self] in
            pending = (url, settings, fps, choice, hasAudio)
            status.withLock { dropBase = $0.droppedFrames; $0.recordedSeconds = 0; $0.writerError = nil }
        }
    }

    struct Finished: Sendable {
        var url: URL
        var seconds: Double
        var frames: Int
        var droppedFrames: Int
        var filledFrames: Int
    }

    func stopRecording() async throws -> Finished {
        try await withCheckedThrowingContinuation { continuation in
            mediaQueue.async { [self] in
                pending = nil
                guard let recorder else {
                    let message = status.withLock { $0.writerError }
                    continuation.resume(throwing: message.map { NSError(domain: "VTVPro", code: 1, userInfo: [NSLocalizedDescriptionKey: $0]) } ?? CaptureError.noFrames)
                    return
                }
                self.recorder = nil
                let info = Finished(url: recorder.url, seconds: recorder.seconds, frames: recorder.frames,
                                    droppedFrames: status.withLock { $0.droppedFrames } - dropBase,
                                    filledFrames: recorder.filledFrames)
                recorder.finish { continuation.resume(with: $0.map { _ in info }) }
            }
        }
    }

    /// The next frame at full size. Nil when no video arrives.
    func captureStill() async -> CGImage? {
        await withCheckedContinuation { continuation in
            mediaQueue.async { [self] in
                snapshot?(nil)
                let once = OSAllocatedUnfairLock(initialState: false)
                let finish: @Sendable (CGImage?) -> Void = { image in
                    guard once.withLock({ done in defer { done = true }; return !done }) else { return }
                    continuation.resume(returning: image)
                }
                snapshot = finish
                mediaQueue.asyncAfter(deadline: .now() + 3) { finish(nil) }
            }
        }
    }

    private func beginPending(_ buffer: CMSampleBuffer, _ resolution: Resolution) {
        guard let pending else { return }
        var rate: SourceRate?
        var adapts = false
        switch pending.choice {
        case .signal: break
        case .film(let film): rate = SourceRate.carriesFilm(pending.fps) ? film : nil
        case .source:
            // Only in the first three seconds after the video starts.
            if sourceRate.result == .measuring { return }
            if case .rate(let found) = sourceRate.result { rate = found }
            adapts = true
        }
        self.pending = nil
        do {
            recorder = try Recorder(url: pending.url, settings: pending.settings, resolution: resolution, fps: pending.fps, rate: rate, adapts: adapts,
                                    format: buffer.formatDescription, audioChannels: pending.hasAudio ? audioChannels ?? 2 : nil)
        } catch {
            status.withLock { $0.writerError = error.localizedDescription }
        }
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        output === videoOutput ? receive(video: buffer) : receive(audio: buffer, connection)
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOutput { status.withLock { $0.droppedFrames += 1 } }
    }

    private func receive(video buffer: CMSampleBuffer) {
        guard let image = buffer.imageBuffer else { return }
        let resolution = Resolution(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        let pixelFormat = CVPixelBufferGetPixelFormatType(image)
        let isNew = repeats.isNew(image)
        sourceRate.add(time: buffer.presentationTimeStamp.seconds, isNew: isNew)
        let source = sourceRate.result
        beginPending(buffer, resolution)
        let skipped = recorder?.skippedFrames ?? 0
        recorder?.append(video: buffer, isNew: isNew)
        let newlySkipped = (recorder?.skippedFrames ?? 0) - skipped

        let time = buffer.presentationTimeStamp.seconds
        frameTimes.append(time)
        frameTimes.removeAll { $0 < time - 2 }
        let span = time - (frameTimes.first ?? time)
        let fps = span > 0 ? Double(frameTimes.count - 1) / span : 0
        let seconds = recorder?.seconds ?? 0
        let failure = recorder?.error?.localizedDescription
        status.withLock {
            $0.resolution = resolution
            $0.pixelFormat = pixelFormat
            $0.fps = fps
            $0.source = source
            $0.droppedFrames += newlySkipped
            $0.recordedSeconds = seconds
            if let failure { $0.writerError = failure }
        }

        if let snapshot {
            self.snapshot = nil
            let picture = CIImage(cvPixelBuffer: image)
            snapshot(imageContext.createCGImage(picture, from: picture.extent))
        }
    }

    private func receive(audio buffer: CMSampleBuffer, _ connection: AVCaptureConnection) {
        audioChannels = buffer.formatDescription?.audioStreamBasicDescription.map { Int($0.mChannelsPerFrame) }
        recorder?.append(audio: buffer)
        let levels = connection.audioChannels.map { CaptureStatus.level($0.peakHoldLevel) }
        status.withLock { $0.audioLevels = levels }
    }
}
