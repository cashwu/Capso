// App/Sources/SystemShare/SystemSharePicker.swift
import AppKit

/// How a system share reaches the user. Tests replace it so no real share panel opens.
struct SystemSharePicker {
    /// Opens the panel beside `rect` in `view`. `onEnd` runs when the user picks an item
    /// or cancels. The returned closure closes this panel.
    var present: @MainActor (
        _ files: [URL], _ rect: NSRect, _ view: NSView, _ onEnd: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void
    var reportFailure: @MainActor (_ failedCount: Int, _ screen: NSScreen?) -> Void

    static let live = SystemSharePicker(
        present: { files, rect, view, onEnd in
            let panel = SystemSharePanel(files: files, onEnd: onEnd)
            panel.picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
            return { panel.picker.close() }
        },
        reportFailure: { failedCount, screen in
            failureToast?.close()
            failureToast = ToastWindow(
                message: String(localized: "Couldn't prepare \(failedCount) screenshots to share"),
                icon: "exclamationmark.triangle.fill",
                iconColor: .systemOrange,
                screen: screen
            )
            failureToast?.show()
        }
    )

    @MainActor private static var failureToast: ToastWindow?
}

/// Reports the end of one share panel. The picker keeps only a weak reference to its
/// delegate, so this lives as long as the closure that closes the panel.
@MainActor
private final class SystemSharePanel: NSObject, NSSharingServicePickerDelegate {
    let picker: NSSharingServicePicker
    private let onEnd: @MainActor () -> Void

    init(files: [URL], onEnd: @escaping @MainActor () -> Void) {
        picker = NSSharingServicePicker(items: files)
        self.onEnd = onEnd
        super.init()
        picker.delegate = self
    }

    /// `service` is nil when the user cancels or the panel is closed from code.
    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        MainActor.assumeIsolated { onEnd() }
    }
}
