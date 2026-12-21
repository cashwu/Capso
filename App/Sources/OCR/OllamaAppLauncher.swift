import AppKit
import OCRKit

/// Opens the Ollama app in the background, so recognition can start it.
struct OllamaAppLauncher: OllamaLaunching {
    let bundleIdentifier: String

    init(bundleIdentifier: String = "com.electron.ollama") {
        self.bundleIdentifier = bundleIdentifier
    }

    func launch() async throws {
        // Opening a running Ollama again shows its window.
        guard
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
        else { return }
        guard
            let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
        else { throw OllamaOCRError.notInstalled }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        // A hidden Ollama opens no window. This is how the `ollama` command
        // starts the app: `open -j -a Ollama.app --args --fast-startup`.
        configuration.hides = true
        configuration.arguments = ["--fast-startup"]
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}
