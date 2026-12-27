import SwiftUI

@main
struct VTVProApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("VTVPro", id: "main") {
            MainView(model: delegate.model)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1240, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Capture") {
                Button(delegate.model.isRecording ? "Stop Recording" : "Start Recording") {
                    Task { await delegate.model.toggleRecording() }
                }
                .keyboardShortcut("r")
                .disabled(!delegate.model.isRecording && !delegate.model.canRecord)
                Button("Take Snapshot") { Task { await delegate.model.takeSnapshot() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(delegate.model.status.resolution == nil)
                Divider()
                Button(delegate.model.isMonitoring ? "Mute Sound" : "Listen to Sound") { delegate.model.isMonitoring.toggle() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(delegate.model.audioID == nil)
                Divider()
                Button("Show Last File in Finder") { delegate.model.revealLastSaved() }
                    .disabled(delegate.model.lastSaved == nil)
            }
            CommandGroup(before: .toolbar) {
                Button(delegate.model.showsInspector ? "Hide Settings" : "Show Settings") { delegate.model.showsInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = CaptureModel()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting mid-recording saves the movie first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isBusy else { return .terminateNow }
        Task {
            await model.stopRecording()
            while model.isBusy { try? await Task.sleep(for: .milliseconds(50)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
