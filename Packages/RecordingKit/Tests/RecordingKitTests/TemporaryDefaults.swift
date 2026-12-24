import Foundation

/// Holds the preferences of this test run, and is removed when the test process exits.
///
/// A plain suite name would write its plist to `~/Library/Preferences`: `removePersistentDomain` only
/// empties that file, and cfprefsd writes it back after a delete, so every run would leave more behind.
private let temporaryDefaultsDirectory: URL = {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("RecordingKitTests-defaults-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    atexit { try? FileManager.default.removeItem(at: temporaryDefaultsDirectory) }
    return directory
}()

/// A suite name unique to each call. It is an absolute path, which is where the plist is written.
func temporaryDefaultsSuite(_ label: String) -> String {
    temporaryDefaultsDirectory.appendingPathComponent("\(label)-\(UUID().uuidString)").path
}
