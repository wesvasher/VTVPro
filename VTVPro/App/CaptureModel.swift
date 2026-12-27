import AppKit
import AVFoundation
import Observation
import UniformTypeIdentifiers

struct DeviceInfo: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let modelID: String
    let isExternal: Bool
}

@MainActor @Observable
final class CaptureModel {
    enum RecordingState { case idle, recording, finishing }

    let engine = CaptureEngine()
    private let imageService = ImageControlService()

    private(set) var videoDevices: [DeviceInfo] = []
    private(set) var audioDevices: [DeviceInfo] = []
    private(set) var modes: [VideoMode] = []
    private(set) var videoID: String?
    private(set) var audioID: String?
    private(set) var mode: VideoMode?
    private(set) var imageControls: [ImageControl] = []
    private(set) var status = CaptureStatus()
    private(set) var recordingState = RecordingState.idle
    private(set) var cameraDenied = false
    private(set) var microphoneDenied = false
    private(set) var freeBytes: Int64 = 0
    private(set) var lastSaved: URL?
    private(set) var lastSavedDetail = ""
    var errorMessage: String?
    var showsInspector = true

    var settings: RecordingSettings { didSet { save(settings, "recordingSettings") } }
    private(set) var frameRate: FrameRateChoice { didSet { save(frameRate, "frameRate") } }
    var folder: URL { didSet { defaults.set(folder.path, forKey: "folder"); updateFreeSpace() } }
    var isMonitoring = false { didSet { applyVolume() } }
    var volume = 0.8 { didSet { applyVolume(); defaults.set(volume, forKey: "volume") } }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var tick = 0
    @ObservationIgnored private var recordingURL: URL?
    @ObservationIgnored private var applyTask: Task<Void, Never>?

    /// Recording stops on its own before the disk fills up.
    static let minimumFreeBytes: Int64 = 1_000_000_000

    var isRecording: Bool { recordingState == .recording }
    var isBusy: Bool { recordingState != .idle }
    var videoDevice: DeviceInfo? { videoDevices.first { $0.id == videoID } }
    /// The rate recordings are saved at, when it isn't simply every frame the device sends.
    var recordedRate: SourceRate? {
        switch frameRate {
        case .signal: nil
        case .film(let rate): rate
        case .source: if case .rate(let rate) = status.source { rate } else { nil }
        }
    }
    var canRecord: Bool { recordingState == .idle && status.resolution != nil }

    var estimatedBitRate: Int { mode.map { settings.bitRate($0.resolution, fps: recordedRate?.fps ?? $0.fps) } ?? 0 }
    var remainingSeconds: Double? {
        guard estimatedBitRate > 0 else { return nil }
        return max(0, Double(freeBytes - Self.minimumFreeBytes)) * 8 / Double(estimatedBitRate + 256_000)
    }

    init() {
        let defaults = UserDefaults.standard
        settings = Self.load("recordingSettings") ?? RecordingSettings()
        frameRate = Self.load("frameRate") ?? .source
        folder = defaults.string(forKey: "folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? .desktopDirectory
        if defaults.object(forKey: "volume") != nil { volume = defaults.double(forKey: "volume") }
    }

    // MARK: Start

    func start() async {
        guard !started, !ProcessInfo.processInfo.isRunningTests else { return }
        started = true
        updateFreeSpace()
        cameraDenied = !(await AVCaptureDevice.requestAccess(for: .video))
        microphoneDenied = !(await AVCaptureDevice.requestAccess(for: .audio))
        observe(AVCaptureDevice.wasConnectedNotification) { $0.refreshDevices() }
        observe(AVCaptureDevice.wasDisconnectedNotification) { $0.refreshDevices() }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: engine.session, queue: .main) { [weak self] note in
            let message = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
            MainActor.assumeIsolated { self?.errorMessage = message ?? "The capture device stopped." }
        }
        refreshDevices()
        while !Task.isCancelled {
            poll()
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor @Sendable (CaptureModel) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }

    private func poll() {
        let new = engine.currentStatus
        if new != status { status = new }
        tick += 1
        if tick % 20 == 0 { updateFreeSpace() }
        guard isRecording else { return }
        if let error = status.writerError {
            errorMessage = "Recording stopped: \(error)"
            Task { await stopRecording() }
        } else if freeBytes < Self.minimumFreeBytes {
            errorMessage = "Recording stopped because the disk is almost full. What you recorded is saved."
            Task { await stopRecording() }
        }
    }

    private func updateFreeSpace() {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // The "important usage" figure is 0 on volumes that don't support it.
        let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : Int64(values?.volumeAvailableCapacity ?? 0)
        if free != freeBytes { freeBytes = free }
    }

    // MARK: Devices

    func refreshDevices() {
        func find(_ types: [AVCaptureDevice.DeviceType], _ media: AVMediaType) -> [DeviceInfo] {
            AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices.map {
                DeviceInfo(id: $0.uniqueID, name: $0.localizedName, modelID: $0.modelID, isExternal: $0.deviceType == .external)
            }
        }
        videoDevices = find([.external, .continuityCamera, .builtInWideAngleCamera, .deskViewCamera], .video)
        audioDevices = find([.microphone], .audio)

        if let videoID, videoDevices.contains(where: { $0.id == videoID }) {
            if let audioID, !audioDevices.contains(where: { $0.id == audioID }), !isRecording { selectAudio(nil) }
            return
        }
        if isRecording {
            errorMessage = "The capture device was disconnected. What you recorded is saved."
            Task { await stopRecording(); refreshDevices() }
            return
        }
        let saved = defaults.string(forKey: "videoDevice")
        let pick = videoDevices.first { $0.id == saved } ?? videoDevices.first(where: \.isExternal) ?? videoDevices.first
        selectVideo(pick?.id, remember: false)
    }

    func selectVideo(_ id: String?, remember: Bool = true) {
        guard !isBusy else { return }
        videoID = id
        if remember { defaults.set(id, forKey: "videoDevice") }
        modes = id.flatMap { AVCaptureDevice(uniqueID: $0) }?.videoModes ?? []
        let device = videoDevice
        let saved: VideoMode? = device.flatMap { Self.load("mode.\($0.modelID)") }
        mode = (saved.flatMap { modes.contains($0) ? $0 : nil } ?? modes.best).flatMap { fittingMode($0.resolution, $0.pixelFormat) }

        // Use the sound from the same box, unless something else was chosen for it.
        let usb = id.flatMap(USBAddress.init(uniqueID:))
        let paired = audioDevices.first { usb?.matchesAudio(modelID: $0.modelID) == true }
        let savedAudio = device.flatMap { defaults.string(forKey: "audio.\($0.modelID)") }
        audioID = savedAudio == "none" ? nil : (audioDevices.first { $0.id == savedAudio } ?? paired)?.id
        apply()
        Task {
            let controls = await imageService.connect(uniqueID: id)
            if videoID == id { imageControls = controls }
        }
    }

    func selectAudio(_ id: String?) {
        guard !isBusy else { return }
        audioID = id
        if let device = videoDevice { defaults.set(id ?? "none", forKey: "audio.\(device.modelID)") }
        apply()
    }

    func selectResolution(_ resolution: Resolution) { changeMode(resolution, mode?.pixelFormat) }

    func selectPixelFormat(_ format: UInt32) { changeMode(mode?.resolution, format) }

    func selectFrameRate(_ choice: FrameRateChoice) {
        guard !isBusy else { return }
        frameRate = choice
        changeMode(mode?.resolution, mode?.pixelFormat)
    }

    private func changeMode(_ resolution: Resolution?, _ pixelFormat: UInt32?) {
        guard !isBusy, let resolution, let pixelFormat else { return }
        let new = fittingMode(resolution, pixelFormat)
        guard new != mode else { return }
        mode = new
        if let new, let device = videoDevice { save(new, "mode.\(device.modelID)") }
        apply()
    }

    /// The device mode for the frame rate choice. Source and film rates need the fastest one.
    private func fittingMode(_ resolution: Resolution, _ pixelFormat: UInt32) -> VideoMode? {
        let fastest = modes.rates(at: resolution).first ?? 0
        switch frameRate {
        case .signal(let fps):
            // Not every size has every rate; use the nearest it does have.
            let new = modes.closest(resolution, fps: fps, pixelFormat: pixelFormat)
            if let new, new.fps != fps { frameRate = .signal(new.fps) }
            return new
        case .film where !SourceRate.carriesFilm(fastest): frameRate = .source
        case .film, .source: break
        }
        return modes.closest(resolution, fps: fastest, pixelFormat: pixelFormat)
    }

    private func apply() {
        guard !cameraDenied else { return }
        let configuration = CaptureConfiguration(videoID: videoID, mode: mode, audioID: microphoneDenied ? nil : audioID)
        let previous = applyTask
        applyTask = Task {
            await previous?.value
            do { try await engine.apply(configuration) } catch { errorMessage = error.localizedDescription }
            applyVolume()
        }
    }

    private func applyVolume() { engine.setMonitorVolume(isMonitoring ? Float(volume) : 0) }

    // MARK: Image

    func setImage(_ kind: ImageControlKind, to value: Int) {
        guard let index = imageControls.firstIndex(where: { $0.kind == kind }), imageControls[index].value != value else { return }
        imageControls[index].value = value
        Task {
            if !(await imageService.set(kind, to: value)) { errorMessage = "The device didn’t accept the \(kind.label.lowercased()) change." }
        }
    }

    func resetImage() {
        for control in imageControls { setImage(control.kind, to: control.defaultValue) }
    }

    // MARK: Recording

    func toggleRecording() async {
        if isRecording { await stopRecording() } else { startRecording() }
    }

    func startRecording() {
        guard canRecord, let mode else { return }
        updateFreeSpace()
        guard freeBytes > Self.minimumFreeBytes else {
            errorMessage = "There isn’t enough free space to record. Free some up or choose another folder."
            return
        }
        guard let url = newFile(settings.effectiveContainer.rawValue) else { return }
        recordingURL = url
        engine.startRecording(to: url, settings: settings, fps: mode.fps, choice: frameRate, hasAudio: audioID != nil && !microphoneDenied)
        recordingState = .recording
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Recording video")
    }

    func stopRecording() async {
        guard isRecording else { return }
        recordingState = .finishing
        do {
            let result = try await engine.stopRecording()
            lastSaved = result.url
            lastSavedDetail = "\(Self.time(result.seconds)), \(result.frames) frames"
                + (result.droppedFrames > 0 ? ", \(result.droppedFrames) dropped" : "")
                + (result.filledFrames > 0 ? ", \(result.filledFrames) filled" : "")
        } catch {
            errorMessage = errorMessage ?? error.localizedDescription
        }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        recordingState = .idle
    }

    func takeSnapshot() async {
        guard let image = await engine.captureStill() else {
            errorMessage = "No video is arriving, so there’s nothing to save."
            return
        }
        guard let url = newFile("png") else { return }
        let saved = await Task.detached {
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }.value
        if saved {
            lastSaved = url
            lastSavedDetail = "\(image.width) × \(image.height)"
        } else {
            errorMessage = "The snapshot couldn’t be saved."
        }
    }

    private func newFile(_ ext: String) -> URL? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Looking inside makes macOS ask for Desktop or Documents access now, not mid-recording.
            _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            errorMessage = "VTVPro can’t save to “\(folder.lastPathComponent)”. Allow it under Files & Folders in Privacy & Security, or choose another folder.\n\n\(error.localizedDescription)"
            return nil
        }
        let name = RecordingSettings.fileName(date: .now, extension: ext)
        var url = folder.appending(path: name)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\((name as NSString).deletingPathExtension) \(number).\(ext)")
            number += 1
        }
        return url
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }

    func revealLastSaved() {
        if let lastSaved { NSWorkspace.shared.activateFileViewerSelecting([lastSaved]) }
    }

    // MARK: Helpers

    static func time(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    private func save(_ value: some Encodable, _ key: String) { defaults.set(try? JSONEncoder().encode(value), forKey: key) }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

extension ProcessInfo {
    var isRunningTests: Bool { environment["XCTestConfigurationFilePath"] != nil }
}
