// App/Sources/SystemShare/SystemShareButton.swift
import AppKit
import SwiftUI

/// Opens the macOS share panel with the files from `files`, next to itself.
/// Set its look from outside with `.buttonStyle`, as for any button.
struct SystemShareButton<Label: View>: View {
    private let files: @MainActor () async throws -> [URL]
    private let onActiveChanged: @MainActor (Bool) -> Void
    private let label: Label
    @State private var anchor = AnchorReference()

    /// - Parameter onActiveChanged: `true` when a press starts a share, then one `false` when it
    ///   ends for any reason. Not called for a press ignored because files are being prepared.
    init(
        files: @escaping @MainActor () async throws -> [URL],
        onActiveChanged: @escaping @MainActor (Bool) -> Void = { _ in },
        @ViewBuilder label: () -> Label
    ) {
        self.files = files
        self.onActiveChanged = onActiveChanged
        self.label = label()
    }

    var body: some View {
        Button {
            anchor.view?.share()
        } label: {
            label
        }
        // The button style dims a disabled button.
        .disabled(SystemShareSession.shared.isPreparing)
        .background(SystemShareAnchor(reference: anchor, files: files, onActiveChanged: onActiveChanged))
    }
}

@MainActor
private final class AnchorReference {
    weak var view: SystemShareAnchorView?
}

private struct SystemShareAnchor: NSViewRepresentable {
    let reference: AnchorReference
    let files: @MainActor () async throws -> [URL]
    let onActiveChanged: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> SystemShareAnchorView {
        SystemShareAnchorView(files: files, onActiveChanged: onActiveChanged)
    }

    func updateNSView(_ view: SystemShareAnchorView, context: Context) {
        reference.view = view
        view.files = files
        view.onActiveChanged = onActiveChanged
    }
}

/// Marks where the button is, so the panel opens next to it.
final class SystemShareAnchorView: NSView {
    var files: @MainActor () async throws -> [URL]
    var onActiveChanged: @MainActor (Bool) -> Void

    init(
        files: @escaping @MainActor () async throws -> [URL],
        onActiveChanged: @escaping @MainActor (Bool) -> Void
    ) {
        self.files = files
        self.onActiveChanged = onActiveChanged
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Clicks belong to the button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func share() {
        SystemShareSession.shared.share(from: self, files: files, onActiveChanged: onActiveChanged)
    }
}
