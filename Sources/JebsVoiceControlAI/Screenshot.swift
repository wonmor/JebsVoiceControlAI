import AppKit
import ScreenCaptureKit

/// Takes one picture of the front window for a local vision model. It stays in memory and is never saved.
@MainActor enum Screenshot {
    static func frontWindow(processID: pid_t) async throws -> Data {
        guard CGPreflightScreenCaptureAccess() else {
            throw PlannerFailure.unavailable("This window has no readable buttons, and screenshots need the Screen Recording permission. See Settings.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.owningApplication?.processID == processID && $0.windowLayer == 0 && $0.frame.width > 100 })
        else { throw PlannerFailure.unavailable("There is no window to look at.") }
        let configuration = SCStreamConfiguration()
        let scale = min(1, 1_280 / max(window.frame.width, window.frame.height))
        configuration.width = Int(window.frame.width * scale)
        configuration.height = Int(window.frame.height * scale)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
        else { throw PlannerFailure.unavailable("The picture could not be read.") }
        return data
    }
}
