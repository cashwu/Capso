// App/Sources/History/HistoryQuickLook.swift
import AppKit
import HistoryKit
import Quartz
import SwiftUI

/// The preview Space opens in History. It shows one capture at a time, and follows the selection.
@MainActor
final class HistoryQuickLook {
    private let panel: HistoryQuickLookPanel

    /// The file in the preview.
    private(set) var url: URL?

    /// What Space previews: the grid on screen, the main one or a collection's, sets it.
    var space: (@MainActor () -> Void)?

    init(panel: HistoryQuickLookPanel) {
        self.panel = panel
    }

    var isOpen: Bool { panel.isVisible() }

    /// Space: closes an open preview, else opens `url` if there is one.
    func toggle(_ url: URL?) {
        if isOpen {
            panel.close()
        } else if let url {
            self.url = url
            panel.open()
        }
    }

    /// Escape in the history window, which may have the keys while the preview is open (after a
    /// click in the grid, for one). Returns whether there was a preview to close.
    func close() -> Bool {
        guard isOpen else { return false }
        panel.close()
        return true
    }

    /// Shows `url` in an open preview, or closes it when `url` is nil. Does nothing while closed.
    func update(_ url: URL?) {
        guard isOpen else { return }
        guard let url else {
            // The panel stays open with nothing in it, so it is closed here.
            panel.close()
            return
        }
        guard url != self.url else { return }
        self.url = url
        panel.reload()
    }

    /// The anchor when it is selected and listed, else the first listed selection.
    static func previewID(selection: Set<UUID>, anchorID: UUID?, entries: [HistoryEntry]) -> UUID? {
        if let anchorID, selection.contains(anchorID), entries.contains(where: { $0.id == anchorID }) {
            return anchorID
        }
        return entries.first { selection.contains($0.id) }?.id
    }
}

/// The system preview panel. Tests replace it so no real preview opens.
struct HistoryQuickLookPanel {
    var isVisible: @MainActor () -> Bool
    var open: @MainActor () -> Void
    var reload: @MainActor () -> Void
    var close: @MainActor () -> Void

    static let live = HistoryQuickLookPanel(
        // Asking `shared()` would create the panel, so the visibility check doesn't.
        isVisible: { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isVisible == true },
        open: {
            QLPreviewPanel.shared()?.makeKeyAndOrderFront(nil)
            QLPreviewPanel.shared()?.reloadData()
        },
        reload: { QLPreviewPanel.shared()?.reloadData() },
        close: {
            guard QLPreviewPanel.sharedPreviewPanelExists() else { return }
            QLPreviewPanel.shared()?.orderOut(nil)
        }
    )
}

extension View {
    /// Keeps an open preview on the item `previewID` returns, and closes it when this view goes away.
    func followSelection(
        _ previewID: @escaping @MainActor () -> UUID?, in quickLook: HistoryQuickLook,
        url: @escaping @MainActor (UUID) -> URL?
    ) -> some View {
        modifier(FollowSelection(previewID: previewID, quickLook: quickLook, url: url))
    }
}

private struct FollowSelection: ViewModifier {
    let previewID: @MainActor () -> UUID?
    let quickLook: HistoryQuickLook
    let url: @MainActor (UUID) -> URL?

    func body(content: Content) -> some View {
        // Followed on every update rather than with `onChange`: SwiftUI sometimes skips `onChange`
        // when a key press updates the view more than once, and then never sees the change again.
        // The item is read when the queued update runs, because an update can carry an older one.
        // Set on every update: only the grid on screen updates, so it is the last to set it.
        setSpace()
        if quickLook.isOpen {
            // After the update, which must not change the panel. `update` ignores the file already shown.
            DispatchQueue.main.async { quickLook.update(previewID().flatMap(url)) }
        }
        return content
            .onAppear { setSpace() }
            .onDisappear { quickLook.update(nil) }
    }

    private func setSpace() {
        // Weak, since `quickLook` keeps the closure.
        quickLook.space = { [weak quickLook, previewID, url] in quickLook?.toggle(previewID().flatMap(url)) }
    }
}
