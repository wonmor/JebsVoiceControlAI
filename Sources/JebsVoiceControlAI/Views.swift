import AVFoundation
import Speech
import SwiftUI
import VoiceControlCore

struct StatusView: View {
    let model: AppModel

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: glyph).font(.title2).foregroundStyle(tint).frame(width: 30)
                        .symbolEffect(.variableColor, isActive: model.phase == .listening)
                    VStack(alignment: .leading, spacing: 3) {
                        if !model.transcript.isEmpty { Text(model.transcript).font(.headline).lineLimit(3) }
                        Text(line).font(.callout).foregroundStyle(.secondary).lineLimit(4)
                    }
                    Spacer(minLength: 0)
                    if canStop {
                        Button { model.stop("Stopped") } label: { Label("Stop", systemImage: "hand.raised.fill") }
                            .buttonStyle(.borderedProminent).tint(.red).help("Stop now. Escape does the same.")
                    }
                }
                if case .asking(let question) = model.phase {
                    Divider()
                    ScrollView { Text(verbatim: question).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 80)
                    HStack {
                        Spacer()
                        Button("Don't do it") { model.reply(false) }
                        Button("Do it") { model.reply(true) }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary))
        }
        .padding(8)
    }

    private var canStop: Bool {
        switch model.phase { case .listening, .hearing, .working: true; default: false }
    }

    private var glyph: String {
        switch model.phase {
        case .idle, .listening: "waveform.badge.mic"
        case .hearing: "ear"
        case .working: "cursorarrow.motionlines"
        case .asking: "questionmark.bubble"
        case .stopped: "hand.raised"
        case .ended(_, let failed): failed ? "exclamationmark.bubble" : "checkmark"
        }
    }

    private var tint: Color {
        switch model.phase {
        case .asking: .orange
        case .ended(_, true): .orange
        default: .accentColor
        }
    }

    private var line: String {
        switch model.phase {
        case .idle: ""
        case .listening: "Listening"
        case .hearing: "Reading your words"
        case .working: model.step.isEmpty ? "Starting" : model.step
        case .asking: "Waiting for your answer"
        case .stopped(let message), .ended(let message, _): message
        }
    }
}

struct MicrophoneSign: View {
    let model: AppModel

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Label(text, systemImage: "mic.fill")
                .font(.callout.weight(.medium)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(model.voiceState == .asleep ? Color(red: 0.20, green: 0.24, blue: 0.62) : Color(red: 0.74, green: 0.10, blue: 0.14), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(4)
    }

    private var text: String {
        if model.phase == .listening || model.phase == .hearing { return "Microphone on, hearing you" }
        return switch model.voiceState {
        case .asleep: "Microphone on, say \"\(VoiceSession.wakePhrase)\""
        case .awake: "Microphone on, go ahead"
        case .dictating: "Microphone on, dictation"
        case .asking: "Microphone on, yes or no?"
        }
    }
}

struct CommandField: View {
    let model: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "keyboard").font(.title2).foregroundStyle(.tint)
            TextField("Try: open TextEdit and type hello", text: $text)
                .textFieldStyle(.plain).font(.title3).focused($focused)
                .onSubmit { model.submit(text) }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary))
        .padding(8)
        .onAppear { focused = true }
    }
}

struct NumbersView: View {
    let elements: [ScreenElement]
    let origin: CGPoint

    var body: some View {
        Canvas { context, _ in
            for element in elements where !element.frame.isEmpty {
                let text = context.resolve(Text(verbatim: "\(element.id)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white))
                let size = text.measure(in: CGSize(width: 60, height: 20))
                let box = CGRect(x: element.frame.minX - origin.x, y: element.frame.minY - origin.y, width: size.width + 8, height: size.height + 2)
                context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(.indigo.opacity(0.92)))
                context.draw(text, in: box.insetBy(dx: 4, dy: 1))
            }
        }
    }
}

struct SettingsView: View {
    let model: AppModel
    @Bindable var settings: AppSettings
    @State private var refresh = 0
    @State private var serverResult = ""

    @State private var languages: [String] = []
    @State private var speechProblem: String?
    @State private var downloading = false

    var body: some View {
        Form {
            Section("Permissions") {
                permission("Accessibility", "Needed to read buttons, click and type.", granted: ScreenReader.isTrusted, pane: "Privacy_Accessibility")
                permission("Microphone", "Needed to hear you.",
                           granted: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, pane: "Privacy_Microphone")
                if settings.screenshots {
                    permission("Screen Recording", "Only for the optional screenshot fallback.", granted: CGPreflightScreenCaptureAccess(), pane: "Privacy_ScreenCapture")
                }
            }
            .id(refresh)

            Section("Hands-free") {
                Toggle("Always listen for \"\(VoiceSession.wakePhrase)\"", isOn: $settings.handsFree)
                Toggle("Speak replies", isOn: $settings.speaksReplies)
                Toggle("Open at login", isOn: $settings.opensAtLogin)
                Text("While this is on, the microphone stays on and a sign shows it. Audio is understood on this Mac, never stored and never sent. Say \"go to sleep\" to pause, or \"stop listening\" to turn the microphone off.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Speaking") {
                Picker("Hold to talk", selection: $settings.talkKey) { ForEach(TalkKey.allCases) { Text($0.title).tag($0) } }
                LabeledContent("Type a command", value: "Control + Option + T")
                Picker("Language", selection: $settings.language) {
                    ForEach(languages, id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0) }
                }
                if let speechProblem {
                    note(speechProblem)
                    Button(downloading ? "Downloading" : "Download this language from Apple") { download() }.disabled(downloading)
                }
                Text("Simple commands are understood in English. Other languages go to the local model.").font(.caption).foregroundStyle(.secondary)
            }

            Section("Local model") {
                Picker("For harder requests, use", selection: $settings.planner) {
                    Text("Apple's on-device model").tag(PlannerChoice.apple)
                    Text("A model server on this Mac").tag(PlannerChoice.server)
                    Text("No model").tag(PlannerChoice.none)
                }
                if settings.planner == .apple, let problem = ApplePlanner.problem { note(problem) }
                if settings.planner == .server {
                    Picker("Server type", selection: $settings.serverKind) {
                        Text("Ollama").tag(ServerKind.ollama)
                        Text("MLX, LM Studio or llama.cpp").tag(ServerKind.chatCompletions)
                    }
                    TextField("Address", text: $settings.serverAddress)
                    TextField("Model name", text: $settings.modelName)
                    if case .failure(let error) = Result(catching: { try LoopbackAddress(settings.serverAddress) }) { note(error.localizedDescription) }
                    Toggle("Look at a screenshot when a window has no readable buttons", isOn: $settings.screenshots)
                    HStack {
                        Button("Check server") { check() }
                        Text(serverResult).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Stepper("Stop after \(settings.stepLimit) steps", value: $settings.stepLimit, in: 1...Engine.hardStepLimit)
            }

            Section("Privacy") {
                Text("Speech, planning and screen reading happen on this Mac. The app connects only to a model server on this Mac, if you choose one. It keeps no history and sends no statistics.")
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
        .task {
            languages = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
        }
        .task(id: "\(settings.language) \(downloading)") { speechProblem = await Listener.problem(language: settings.language) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
    }

    private func download() {
        downloading = true
        Task {
            try? await Listener.download(language: settings.language)
            downloading = false
        }
    }

    private func check() {
        serverResult = "Checking"
        Task {
            do {
                let planner = try ServerPlanner(address: settings.serverAddress, kind: settings.serverKind, model: settings.modelName, screenshots: false)
                let start = ContinuousClock.now
                _ = try await planner.nextAction(request: "Do nothing. Reply done.", history: [], screen: ScreenSnapshot(appName: "Test", bundleID: "test"))
                serverResult = "Works. Answered in \((ContinuousClock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))"
            } catch { serverResult = error.localizedDescription }
        }
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.bubble").font(.callout).foregroundStyle(.orange)
    }

    private func permission(_ name: String, _ reason: String, granted: Bool, pane: String) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark" : "lock").foregroundStyle(granted ? .green : .orange).frame(width: 22)
            VStack(alignment: .leading) {
                Text(name)
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted { Text("On").foregroundStyle(.secondary) } else {
                Button("Open System Settings") {
                    request(pane)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }

    /// Asks macOS to list this app in the right pane. Only the user can turn the switch on.
    private func request(_ pane: String) {
        switch pane {
        case "Privacy_Accessibility": _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case "Privacy_ScreenCapture": CGRequestScreenCaptureAccess()
        default: Task { try? await Microphone.requestPermission(); refresh += 1 }
        }
    }
}
