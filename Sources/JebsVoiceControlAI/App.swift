import SwiftUI
import VoiceControlCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.start()
            if !ScreenReader.isTrusted { AppModel.shared.showSettings() }
            #if DEBUG
            if let index = CommandLine.arguments.firstIndex(of: "--cues"), CommandLine.arguments.count > index + 1 {
                AppModel.shared.listen(to: TestAudio(cues: CommandLine.arguments[index + 1]), echo: CommandLine.arguments.contains("--echo"))
            }
            // Development builds only. A release build must not take commands from other programs.
            if let index = CommandLine.arguments.firstIndex(of: "--run"), CommandLine.arguments.count > index + 1 {
                AppModel.shared.execute(CommandLine.arguments[index + 1])
            }
            #endif
        }
    }
}

@main struct JebsVoiceControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        if CommandLine.arguments.contains("--plan") { DryRun.start() }
    }

    var body: some Scene {
        MenuBarExtra("Jeb's Voice Control AI", systemImage: AppModel.shared.microphoneIsOn ? "mic.fill" : "waveform.badge.mic") {
            let model = AppModel.shared
            Toggle("Listen for \"\(VoiceSession.wakePhrase)\"", isOn: Binding { model.settings.handsFree } set: { model.settings.handsFree = $0 })
            Text("Hold \(model.settings.talkKey.title) to talk")
            Button("Type a Command (Control + Option + T)") { model.showCommandField() }
            Button("Show Numbers") { model.execute("show numbers") }
            Button("Stop") { model.stop("Stopped") }.disabled(model.phase == .idle)
            Divider()
            Button("Settings") { model.showSettings() }
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}
