import AppKit
import SwiftUI
import VoiceControlCore

/// A panel that floats over other apps without taking their place in front.
private final class FloatingPanel: NSPanel {
    private let acceptsKeys: Bool
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }

    init(acceptsKeys: Bool) {
        self.acceptsKeys = acceptsKeys
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

/// Lets a button in the overlay work on the first click.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class Windows {
    private var status: FloatingPanel?
    private var command: FloatingPanel?
    private var numbers: FloatingPanel?
    private var settings: NSWindow?
    private var sign: FloatingPanel?

    private var visibleFrame: CGRect { (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero }

    func showStatus(model: AppModel) {
        let panel = status ?? {
            let panel = FloatingPanel(acceptsKeys: false)
            panel.contentView = FirstClickView(rootView: StatusView(model: model))
            status = panel
            return panel
        }()
        let size = CGSize(width: 460, height: 250)
        panel.setFrame(CGRect(x: visibleFrame.midX - size.width / 2, y: visibleFrame.minY + 16, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    /// The sign that stays on screen for as long as the microphone is on.
    func showMicrophoneSign(_ model: AppModel?) {
        guard let model else { sign?.orderOut(nil); return }
        let panel = sign ?? FloatingPanel(acceptsKeys: false)
        sign = panel
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: MicrophoneSign(model: model))
        let size = CGSize(width: 330, height: 44)
        panel.setFrame(CGRect(x: visibleFrame.maxX - size.width - 12, y: visibleFrame.minY + 12, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    func hideStatus() { status?.orderOut(nil) }

    func showCommandField(model: AppModel) {
        let panel = command ?? FloatingPanel(acceptsKeys: true)
        command = panel
        panel.contentView = NSHostingView(rootView: CommandField(model: model))
        let size = CGSize(width: 560, height: 84)
        panel.setFrame(CGRect(x: visibleFrame.midX - size.width / 2, y: visibleFrame.midY + 120, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hideCommandField() { command?.orderOut(nil) }

    func showNumbers(_ screen: ScreenSnapshot?) {
        guard let screen, let first = NSScreen.screens.first else { numbers?.orderOut(nil); return }
        let panel = numbers ?? FloatingPanel(acceptsKeys: false)
        numbers = panel
        panel.ignoresMouseEvents = true
        let area = NSScreen.screens.map(\.frame).reduce(first.frame) { $0.union($1) }
        // Accessibility counts down from the top of the first screen; AppKit counts up from its bottom.
        let origin = CGPoint(x: area.minX, y: first.frame.maxY - area.maxY)
        panel.contentView = NSHostingView(rootView: NumbersView(elements: screen.elements, origin: origin))
        panel.setFrame(area, display: true)
        panel.orderFrontRegardless()
    }

    func showSettings(model: AppModel) {
        if settings == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 540, height: 760), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Jeb's Voice Control AI Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model, settings: model.settings))
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }
}
