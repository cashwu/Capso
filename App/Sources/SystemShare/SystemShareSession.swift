// App/Sources/SystemShare/SystemShareSession.swift
import AppKit
import Observation

/// Thrown when any image of a share could not be prepared; nothing is shared then.
struct SystemShareError: Error, Equatable {
    let failedCount: Int
}

/// Runs one system share at a time: prepares the files, then opens the panel.
///
/// It is shared rather than owned by a button because a button can disappear
/// while its files are prepared or its panel is open.
@MainActor
@Observable
final class SystemShareSession {
    static let shared = SystemShareSession()

    private(set) var isPreparing = false
    @ObservationIgnored var picker: SystemSharePicker
    @ObservationIgnored private var activeShare: ActiveShare?

    @MainActor
    private final class ActiveShare {
        let onActiveChanged: @MainActor (Bool) -> Void
        var closePanel: (@MainActor () -> Void)?

        init(onActiveChanged: @escaping @MainActor (Bool) -> Void) {
            self.onActiveChanged = onActiveChanged
        }
    }

    init(picker: SystemSharePicker = .live) {
        self.picker = picker
    }

    /// Replaces an open panel at once. Ignored while files are being prepared.
    func share(
        from anchor: NSView,
        files: @escaping @MainActor () async throws -> [URL],
        onActiveChanged: @escaping @MainActor (Bool) -> Void
    ) {
        guard !isPreparing, let window = anchor.window, let contentView = window.contentView else { return }
        isPreparing = true
        // Located now because the anchor may be gone once the files are ready.
        let rect = anchor.convert(anchor.bounds, to: contentView)

        let share = ActiveShare(onActiveChanged: onActiveChanged)
        let replaced = activeShare
        // Set before closing the old panel, so its end is no longer the active one.
        activeShare = share
        replaced?.closePanel?()
        replaced?.onActiveChanged(false)
        onActiveChanged(true)

        Task { [weak window] in
            let result: Result<[URL], SystemShareError>
            do {
                result = .success(try await files())
            } catch {
                result = .failure(error as? SystemShareError ?? SystemShareError(failedCount: 1))
            }
            finishPreparing(share, result: result, rect: rect, window: window)
        }
    }

    private func finishPreparing(
        _ share: ActiveShare, result: Result<[URL], SystemShareError>, rect: NSRect, window: NSWindow?
    ) {
        isPreparing = false
        guard let window, Self.isShown(window), let contentView = window.contentView else {
            end(share)
            return
        }
        switch result {
        case .success(let files):
            share.closePanel = picker.present(files, rect, contentView) { [weak self, weak share] in
                guard let share else { return }
                self?.end(share)
            }
        case .failure(let error):
            end(share)
            picker.reportFailure(error.failedCount, window.screen)
        }
    }

    private func end(_ share: ActiveShare) {
        guard activeShare === share else { return }
        activeShare = nil
        share.onActiveChanged(false)
    }

    private static func isShown(_ window: NSWindow) -> Bool {
        // A card stays visible during its close animation, and is transparent rather than
        // ordered out while its image is dragged to another app.
        if let card = window as? QuickAccessWindow, card.isClosing { return false }
        return window.isVisible && window.alphaValue > 0
    }
}
