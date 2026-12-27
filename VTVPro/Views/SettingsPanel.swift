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
        Section("Video") {
            Picker("Device", selection: Binding(get: { model.videoID }, set: { model.selectVideo($0) })) {
                if model.videoDevices.isEmpty { Text("None").tag(String?.none) }
                ForEach(model.videoDevices) { Text($0.name).tag(String?.some($0.id)) }
            }
            if let mode = model.mode {
                Picker("Resolution", selection: Binding(get: { mode.resolution }, set: { model.selectMode(resolution: $0) })) {
                    ForEach(model.modes.resolutions, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Frame rate", selection: Binding(get: { mode.fps }, set: { model.selectMode(fps: $0) })) {
                    ForEach(model.modes.rates(at: mode.resolution), id: \.self) { Text(VideoMode.fpsLabel($0)).tag($0) }
                }
                Picker("Color", selection: Binding(get: { mode.pixelFormat }, set: { model.selectMode(pixelFormat: $0) })) {
                    ForEach(model.modes.pixelFormats(at: mode.resolution, fps: mode.fps), id: \.self) {
                        Text(VideoMode.label(pixelFormat: $0)).tag($0)
                    }
                }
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

    private var filmNote: String {
        if !model.canRecordFilm {
            "To record a 24 fps source, choose a video mode of 30 fps or more. Slower modes lose some of its frames."
        } else if model.settings.filmRate != nil {
            "Leaves out the frames your device repeats. Most cameras’ 24p is really 23.976 fps."
        } else {
            "For a camera or player that runs at 24 fps: records only its real frames, without the repeats."
        }
    }

    @ViewBuilder private var recording: some View {
        Section {
            Picker("24 fps source", selection: $model.settings.filmRate) {
                Text("Off").tag(FilmRate?.none)
                ForEach(FilmRate.allCases) { Text($0.label).tag(FilmRate?.some($0)) }
            }
            .disabled(!model.canRecordFilm)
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
        } header: {
            Text("Recording")
        } footer: {
            Text(filmNote).foregroundStyle(.secondary)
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
