import Foundation

/// Where Linda keeps its files.
enum AppPaths {
    /// Application Support/Linda inside the app's container on the Mac (the container itself on iPhone).
    static var support: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        #if os(macOS)
        let url = base.appending(path: "Linda", directoryHint: .isDirectory)
        #else
        let url = base
        #endif
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum ErrorText {
    private static let cancelled: Set<String> = [
        URLError(.cancelled).localizedDescription, CancellationError().localizedDescription, "cancelled",
    ]
    static func isCancellation(_ text: String) -> Bool { cancelled.contains(text) }
}
