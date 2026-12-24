import AppKit

/// App names found in the usual folders.
@MainActor final class InstalledApps {
    private var urls: [String: URL] = [:]

    init() { refresh() }

    var names: [String] { Array(urls.keys) }
    func url(for name: String) -> URL? { urls[name] }

    func refresh() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["/System/Applications", "/System/Applications/Utilities", "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
                       "/System/Library/CoreServices/Applications", "/Applications", "/Applications/Utilities"].map { URL(fileURLWithPath: $0) }
            + [home.appendingPathComponent("Applications")]
        var found = ["Finder": URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        for folder in folders {
            for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where item.pathExtension == "app" {
                found[item.deletingPathExtension().lastPathComponent] = item
            }
        }
        urls = found
    }
}
