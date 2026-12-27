import SwiftUI

struct MainView: View {
    @Bindable var model: CaptureModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                PreviewView(session: model.engine.session)
                    .accessibilityLabel("Live video")
                if let message = emptyMessage { message }
            }
            .overlay(alignment: .topLeading) { StatusBadge(model: model).padding(12) }
            ControlBar(model: model)
        }
        .inspector(isPresented: $model.showsInspector) {
            SettingsPanel(model: model)
                .inspectorColumnWidth(min: 290, ideal: 320, max: 420)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.showsInspector.toggle() } label: { Label("Settings", systemImage: "sidebar.trailing") }
                    .help("Show or hide settings (⌥⌘I)")
            }
        }
        .navigationSubtitle(model.videoDevice?.name ?? "")
        .alert("VTVPro", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
        .task { await model.start() }
    }

    private var emptyMessage: AnyView? {
        if model.cameraDenied {
            return AnyView(ContentUnavailableView {
                Label("Camera Access Is Off", systemImage: "video.slash")
            } description: {
                Text("macOS treats capture devices as cameras. Turn on VTVPro in Privacy & Security, then reopen the app.")
            } actions: {
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
            }.environment(\.colorScheme, .dark))
        }
        if model.videoDevices.isEmpty {
            return AnyView(ContentUnavailableView("No Capture Device", systemImage: "cable.connector",
                description: Text("Connect a capture device or camera and it will show up here.")).environment(\.colorScheme, .dark))
        }
        return nil
    }
}

/// What's really arriving, measured from the frames.
private struct StatusBadge: View {
    let model: CaptureModel

    var body: some View {
        if let resolution = model.status.resolution {
            HStack(spacing: 8) {
                if model.isRecording { Circle().fill(.red).frame(width: 8, height: 8) }
                Text(verbatim: "\(resolution.width)×\(resolution.height)")
                Text(String(format: "%.1f fps", model.status.fps))
                if let film = model.activeFilmRate, let new = model.status.newFPS {
                    Text(String(format: "%.1f new → ", new) + film.label)
                        .help("New pictures arriving each second, and the rate being recorded")
                }
                Text(VideoMode.label(pixelFormat: model.status.pixelFormat))
                if model.status.droppedFrames > 0 {
                    Text("\(model.status.droppedFrames) dropped").foregroundStyle(.yellow)
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.6), in: Capsule())
        }
    }
}

private struct ControlBar: View {
    @Bindable var model: CaptureModel

    var body: some View {
        HStack(spacing: 16) {
            Button { Task { await model.toggleRecording() } } label: {
                Label(title, systemImage: model.isRecording ? "stop.fill" : "record.circle")
                    .frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(!model.isRecording && !model.canRecord)
            .help("Start or stop recording (⌘R)")

            Text(CaptureModel.time(model.status.recordedSeconds))
                .font(.title2.monospacedDigit())
                .foregroundStyle(model.isRecording ? .primary : .secondary)

            Button { Task { await model.takeSnapshot() } } label: { Label("Snapshot", systemImage: "camera") }
                .controlSize(.large)
                .disabled(model.status.resolution == nil)
                .help("Save the current frame as a PNG (⇧⌘S)")

            Spacer(minLength: 8)

            if model.lastSaved != nil, !model.isRecording {
                Button { model.revealLastSaved() } label: {
                    Label("Saved \(model.lastSavedDetail)", systemImage: "checkmark.circle").lineLimit(1)
                }
                .buttonStyle(.link)
                .help("Show in Finder")
            }

            if model.audioID != nil {
                AudioMeter(levels: model.status.audioLevels)
                Button { model.isMonitoring.toggle() } label: {
                    Image(systemName: model.isMonitoring ? "speaker.wave.2.fill" : "speaker.slash")
                        .frame(width: 20)
                }
                .help("Listen to the captured sound (⇧⌘M)")
                .accessibilityLabel(model.isMonitoring ? "Mute sound" : "Listen to sound")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    private var title: String {
        switch model.recordingState {
        case .idle: "Record"
        case .recording: "Stop"
        case .finishing: "Saving…"
        }
    }
}

private struct AudioMeter: View {
    let levels: [Float]

    var body: some View {
        VStack(spacing: 3) {
            ForEach(Array((levels.isEmpty ? [-100] : levels.prefix(2)).enumerated()), id: \.offset) { _, level in
                Capsule().fill(.quaternary)
                    .overlay(alignment: .leading) {
                        Capsule().fill(level > -3 ? .red : level > -12 ? .yellow : .green)
                            .frame(width: 90 * CGFloat(min(max((level + 60) / 60, 0), 1)))
                    }
                    .frame(width: 90, height: 5)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Sound level")
        .accessibilityValue(levels.first.map { "\(Int($0)) decibels" } ?? "Silent")
    }
}
