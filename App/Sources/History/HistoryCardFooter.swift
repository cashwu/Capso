// App/Sources/History/HistoryCardFooter.swift
import SwiftUI

/// The area below the image of a history card: the info row, or the toolbar in its place.
struct HistoryCardFooter<Info: View, Toolbar: View>: View {
    private let showsToolbar: Bool
    private let info: Info
    private let toolbar: Toolbar

    init(showsToolbar: Bool, @ViewBuilder info: () -> Info, @ViewBuilder toolbar: () -> Toolbar) {
        self.showsToolbar = showsToolbar
        self.info = info()
        self.toolbar = toolbar()
    }

    var body: some View {
        // The hidden info row keeps its space, so the card never changes size.
        info
            .opacity(showsToolbar ? 0 : 1)
            .overlay {
                if showsToolbar {
                    toolbar.transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
    }
}

/// One icon in the toolbar of a history card. All of it can be clicked.
struct HistoryToolbarCell<Content: View>: View {
    private let content: Content
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary.opacity(0.85))
            .frame(width: 24, height: 28)
            .background(
                .primary.opacity(isHovered && isEnabled ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 5)
            )
            .contentShape(Rectangle())
            // Outside the content, because the drag source is an AppKit view that covers its icon.
            .onHover { isHovered = $0 }
    }
}
