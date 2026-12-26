import AppIntents
import AppKit

/// Opens the WideAwake menu. Compiled into the app too, because an intent that brings the app
/// forward has to exist there, and the system may then run it in either process.
///
/// It opens the containing app by its own URL, so the wideawake:// URL reaches exactly this copy
/// of the app, even when other copies are installed. The app handles the URL by showing its menu.
@available(macOS 26, *)
struct ShowMenuIntent: AppIntent {
    static let title: LocalizedStringResource = "Open WideAwake"
    static let isDiscoverable = false
    /// Bringing the app forward also closes Control Center, which would cover the menu.
    static let supportedModes: IntentModes = .foreground(.immediate)

    func perform() async throws -> some IntentResult {
        guard let url = URL(string: "wideawake://menu") else {
            throw URLError(.badURL)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: Self.containingAppURL, configuration: configuration)
        return .result()
    }

    /// The app that contains this code. Inside the extension, Bundle.main is the .appex, which lies
    /// three levels below the app: WideAwake.app/Contents/PlugIns/X.appex.
    private static var containingAppURL: URL {
        var url = Bundle.main.bundleURL
        if url.pathExtension == "appex" {
            url = url.deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
        }
        return url
    }
}
