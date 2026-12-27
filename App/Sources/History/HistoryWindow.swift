// App/Sources/History/HistoryWindow.swift
import AppKit
import Quartz
import SwiftUI

@MainActor
final class HistoryWindow {
    private var window: NSWindow?
    private let coordinator: HistoryCoordinator
    private let quickLook: HistoryQuickLook

    init(coordinator: HistoryCoordinator, quickLookPanel: HistoryQuickLookPanel = .live) {
        self.coordinator = coordinator
        quickLook = HistoryQuickLook(panel: quickLookPanel)
    }

    func show() {
        if let window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = HistoryNSWindow(
            quickLook: quickLook,
            contentRect: NSRect(x: 0, y: 0, width: 940, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.history = coordinator
        // Switching between inline search and its compact button changes the key view loop.
        window.autorecalculatesKeyViewLoop = true
        window.identifier = DockPresenceController.windowIdentifier
        window.title = String(localized: "Screenshot History")
        window.minSize = NSSize(width: 480, height: 400)
        window.isReleasedWhenClosed = false
        window.center()

        let visualEffect = NSVisualEffectView()
        visualEffect.blendingMode = .behindWindow
        visualEffect.material = .sidebar
        visualEffect.state = .active
        window.contentView = visualEffect

        let hostingView = NSHostingView(rootView: HistoryView(coordinator: coordinator, quickLook: quickLook))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        visualEffect.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
        ])

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func toggle() {
        guard let window else {
            show()
            return
        }

        if window.isVisible, !window.isMiniaturized {
            window.orderOut(nil)
        } else {
            show()
        }
    }

#if DEBUG
    var isVisibleForTesting: Bool {
        window?.isVisible == true && window?.isMiniaturized == false
    }
#endif
}

/// Hosts the preview of the history grid. The preview passes on the arrow keys it gets, and they
/// move the selection here as if this window had them.
private final class HistoryNSWindow: NSWindow, QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    weak var history: HistoryCoordinator?
    private let quickLook: HistoryQuickLook

    init(
        quickLook: HistoryQuickLook, contentRect: NSRect, styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType, defer flag: Bool
    ) {
        self.quickLook = quickLook
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
    }

    override func resignKey() {
        history?.resetGridFocusRing()
        super.resignKey()
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        // Older SDKs don't mark these callbacks main-actor, though AppKit calls them there.
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
        }
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { quickLook.url == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { quickLook.url }.map { $0 as NSURL }
    }

    /// The preview asks about keys it doesn't use itself. The arrow keys go to this window's focused
    /// view, the grid, which handles them even though this window isn't the key window.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        let arrows: [NSEvent.SpecialKey] = [.leftArrow, .rightArrow, .upArrow, .downArrow]
        guard event.type == .keyDown, let key = event.specialKey, arrows.contains(key) else { return false }
        sendEvent(event)
        return true
    }

    // The preview would outlast the window it follows.

    override func close() {
        quickLook.update(nil)
        super.close()
    }

    override func orderOut(_ sender: Any?) {
        quickLook.update(nil)
        super.orderOut(sender)
    }

    override func miniaturize(_ sender: Any?) {
        quickLook.update(nil)
        super.miniaturize(sender)
    }

    /// While the search field is being edited, keys go to it as usual: Space types a space and Tab
    /// leaves the field.
    ///
    /// Otherwise Tab doesn't move the keys from the grid. With keyboard navigation on, it would put
    /// them on a button, which Space would then press instead of previewing. Control-Tab and
    /// Option-Tab move them too. SwiftUI moves them itself, so the key is dropped before it gets
    /// there. Click the search field or press Command-F to search.
    ///
    /// Space always previews, whichever view has the keys. Coming back from another app can put them
    /// on a button at the top, which Space would press.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            history?.resetGridFocusRing()
        default: break
        }
        guard !(firstResponder is NSText) else {
            if event.type == .keyDown {
                // SwiftUI can deliver the focus change after keyUp or flagsChanged.
                history?.pendingGridTab = event.keyCode == 48
                    && event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            }
            super.sendEvent(event)
            return
        }
        if event.type == .keyDown, event.keyCode == 48 { return }
        if event.isPreviewKeyDown, let space = quickLook.space {
            // Holding Space would open and close the preview over and over.
            if !event.isARepeat { space() }
            return
        }
        super.sendEvent(event)
    }
}

extension SavePanelPresentation {
    /// A sheet on the history window. `runModal` holds all of Capso until the panel closes, even
    /// when the panel is behind other apps, so area and window capture stop responding meanwhile.
    /// Without a visible history window, it runs the panel modally as before. The window's sheet
    /// blocks a second request from it, so only the wait before the sheet shows is guarded.
    static let historySheet: SavePanelPresentation = {
        var presentation = SavePanelPresentation.live
        presentation.begin = { panel, completion in
            guard let window = NSApp.windows.first(where: { $0 is HistoryNSWindow && $0.isVisible }) else {
                completion(run(panel))
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            panel.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { completion(response == .OK ? panel.url : nil) }
            }
        }
        return presentation
    }()
}
