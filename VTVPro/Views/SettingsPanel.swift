import SwiftUI

struct SettingsPanel: View {
    @Bindable var model: CaptureModel

    var body: some View {
        Form {
            video.disabled(model.isBusy)
            audio
            if !model.imageControls.isEmpty { image }
            recording.disabled(model.isBusy)
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var video: some View {
        Section {
            Picker("Device", selection: Binding(get: { model.videoID }, set: { model.selectVideo($0) })) {
                if model.videoDevices.isEmpty { Text("None").tag(String?.none) }
                ForEach(model.videoDevices) { Text($0.name).tag(String?.some($0.id)) }
            }
            if let mode = model.mode {
                Picker("Resolution", selection: Binding(get: { mode.resolution }, set: { model.selectResolution($0) })) {
                    ForEach(model.modes.resolutions, id: \.self) { Text($0.label).tag($0) }
                }
                let rates = model.modes.rates(at: mode.resolution)
                Picker("Frame rate", selection: Binding(get: { model.frameRate }, set: { model.selectFrameRate($0) })) {
                    Text("Source").tag(FrameRateChoice.source)
                    Divider()
                    ForEach(rates, id: \.self) { Text(VideoMode.fpsLabel($0)).tag(FrameRateChoice.signal($0)) }
                    if SourceRate.carriesFilm(rates.first ?? 0) {
                        Divider()
                        ForEach(SourceRate.film) { Text("\($0.label) film").tag(FrameRateChoice.film($0)) }
                    }
                }
                Picker("Color", selection: Binding(get: { mode.pixelFormat }, set: { model.selectPixelFormat($0) })) {
                    ForEach(model.modes.pixelFormats(at: mode.resolution, fps: mode.fps), id: \.self) {
                        Text(VideoMode.label(pixelFormat: $0)).tag($0)
                    }
                }
            }
        } header: {
            Text("Video")
        } footer: {
            if let note = frameRateNote { Text(note).foregroundStyle(.secondary) }
        }
    }

    private var frameRateNote: String? {
        guard let mode = model.mode else { return nil }
        let signal = VideoMode.fpsLabel(mode.fps)
        switch model.frameRate {
        case .signal: return nil
        case .film(let rate): return "Keeps only new frames and saves them at an even \(rate.label)."
        case .source:
            if !SourceRate.carriesFilm(mode.fps) {
                return "This size tops out at \(signal) on this device, so a faster source loses frames. A smaller size may keep them all."
            }
            switch model.status.source {
            case .measuring: return "Measuring the source…"
            case .signal: return "Recording every frame the device sends."
            case .rate(let rate): return "Source runs at \(rate.label). Repeated frames are left out."
            }
        }
    }

    private var audio: some View {
        Section("Audio") {
            Picker("Device", selection: Binding(get: { model.audioID }, set: { model.selectAudio($0) })) {
                Text("None").tag(String?.none)
                ForEach(model.audioDevices) { Text($0.name).tag(String?.some($0.id)) }
            }
            .disabled(model.isBusy)
            if model.microphoneDenied {
                Text("Turn on VTVPro under Microphone in Privacy & Security to capture sound.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if model.audioID != nil {
                Toggle("Listen while capturing", isOn: $model.isMonitoring)
                if model.isMonitoring {
                    Slider(value: $model.volume, in: 0...1) { Text("Volume") }
                }
            }
        }
    }

    private var image: some View {
        Section {
            ForEach(model.imageControls) { control in
                LabeledContent(control.kind.label) {
                    HStack {
                        Slider(value: Binding(get: { Double(control.value) }, set: { model.setImage(control.kind, to: Int($0.rounded())) }),
                               in: Double(control.range.lowerBound)...Double(control.range.upperBound))
                            .accessibilityLabel(control.kind.label)
                        Text("\(control.value)").monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    }
                }
            }
            Button("Reset Image") { model.resetImage() }
                .disabled(model.imageControls.allSatisfy { $0.value == $0.defaultValue })
        } header: {
            Text("Image")
        } footer: {
            Text("Adjusted inside the device, so recordings change too.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var recording: some View {
        Section("Recording") {
            Picker("Codec", selection: $model.settings.codec) {
                ForEach(RecordingCodec.allCases) { Text($0.label).tag($0) }
            }
            if !model.settings.codec.isProRes {
                Picker("Quality", selection: $model.settings.quality) {
                    ForEach(RecordingQuality.allCases) { Text($0.label).tag($0) }
                }
                if model.settings.quality == .custom {
                    LabeledContent("Bit rate") {
                        HStack {
                            Slider(value: $model.settings.customMegabits, in: 5...200).accessibilityLabel("Bit rate")
                            Text("\(Int(model.settings.customMegabits)) Mbps").monospacedDigit().frame(width: 66, alignment: .trailing)
                        }
                    }
                }
                Picker("File type", selection: $model.settings.container) {
                    ForEach(RecordingContainer.allCases) { Text($0.label).tag($0) }
                }
            }
            if model.settings.effectiveContainer == .mov {
                Toggle("Uncompressed audio", isOn: $model.settings.losslessAudio)
            }
            LabeledContent("Save to") {
                Button(model.folder.lastPathComponent) { model.chooseFolder() }.help(model.folder.path)
            }
        }
        Section {
            LabeledContent("Video bit rate", value: "\(model.settings.codec.isProRes ? "About " : "")\(model.estimatedBitRate / 1_000_000) Mbps")
            LabeledContent("Free space", value: ByteCountFormatter.string(fromByteCount: model.freeBytes, countStyle: .file))
            if let seconds = model.remainingSeconds {
                LabeledContent("Room for about", value: Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
            }
        }
    }
}
