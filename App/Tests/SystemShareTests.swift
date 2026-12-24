import AppKit
import CaptureKit
import SharedKit
import SwiftUI
import XCTest
@testable import Capso

/// Every test replaces the picker, so the real macOS share panel never opens.
@MainActor
final class SystemShareTests: XCTestCase {
    private var events: [String] = []
    private var panels: [Panel] = []
    private var failures: [Failure] = []
    private var enabled: [String: Bool] = [:]
    private var windows: [NSWindow] = []
    private var originalPicker: SystemSharePicker?

    private struct Panel {
        let files: [URL]
        let rect: NSRect
        let view: NSView
        let onEnd: @MainActor () -> Void
    }

    private struct Failure {
        let count: Int
        let screen: NSScreen?
    }

    override func setUp() async throws {
        originalPicker = SystemShareSession.shared.picker
        SystemShareSession.shared.picker = SystemSharePicker(
            present: { [unowned self] files, rect, view, onEnd in
                panels.append(Panel(files: files, rect: rect, view: view, onEnd: onEnd))
                let number = panels.count
                events.append("open \(number)")
                return { [unowned self] in
                    events.append("close \(number)")
                    // The real panel also reports its end when it is closed from code.
                    onEnd()
                }
            },
            reportFailure: { [unowned self] count, screen in
                events.append("failed")
                failures.append(Failure(count: count, screen: screen))
            }
        )
    }

    override func tearDown() async throws {
        // Leave the shared session without an open panel, whatever the test did.
        panels.forEach { $0.onEnd() }
        XCTAssertFalse(SystemShareSession.shared.isPreparing)
        if let originalPicker { SystemShareSession.shared.picker = originalPicker }
        windows.forEach { $0.close() }
        windows = []
    }

    // MARK: - Opening the panel

    func testClickOpensPanelWithThePreparedFilesNextToTheButton() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SystemShareTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ["A.png", "B.png"].map { directory.appendingPathComponent($0) }
        let window = makeWindow()
        show(button("A") {
            for file in files { try Data([1]).write(to: file) }
            return files
        }, in: window)

        try click(in: window)
        try await wait { !self.panels.isEmpty }

        let panel = try XCTUnwrap(panels.first)
        XCTAssertEqual(panel.files, files)
        XCTAssertTrue(panel.files.allSatisfy { FileManager.default.isReadableFile(atPath: $0.path) })
        XCTAssertIdentical(panel.view, window.contentView)
        XCTAssertEqual(panel.rect, try buttonFrame(in: window))
        XCTAssertEqual(events, ["A true", "open 1"])

        panel.onEnd()
        XCTAssertEqual(events, ["A true", "open 1", "A false"])
        panel.onEnd()
        XCTAssertEqual(events, ["A true", "open 1", "A false"], "The end is reported once")
    }

    func testPanelOpensAtTheButtonEvenIfItDisappearsWhilePreparing() async throws {
        let gate = Gate()
        let window = makeWindow()
        show(button("A") { await gate.wait(); return [] }, in: window)
        let frame = try buttonFrame(in: window)
        try anchor(in: window).share()

        // History shows its button only while the pointer is over the screenshot.
        show(Color.clear, in: window)
        try await wait { self.findAnchor(in: window) == nil }
        gate.open()
        try await wait { !self.panels.isEmpty }

        XCTAssertEqual(panels.first?.rect, frame)
        XCTAssertIdentical(panels.first?.view, window.contentView)
    }

    // MARK: - Failure (R3)

    func testFailedPreparationReportsTheCountAndOpensNoPanel() async throws {
        let window = makeWindow()
        show(button("A") { throw SystemShareError(failedCount: 2) }, in: window)

        try anchor(in: window).share()
        try await wait { !self.failures.isEmpty }

        XCTAssertEqual(failures.map(\.count), [2])
        XCTAssertNotNil(window.screen)
        XCTAssertEqual(failures.first?.screen, window.screen)
        XCTAssertEqual(events.filter { $0 != "failed" }, ["A true", "A false"])
        XCTAssertTrue(panels.isEmpty)
        XCTAssertFalse(SystemShareSession.shared.isPreparing)
    }

    func testOtherErrorsAreReportedAsOneFailure() async throws {
        let window = makeWindow()
        show(button("A") { throw CocoaError(.fileNoSuchFile) }, in: window)

        try anchor(in: window).share()
        try await wait { !self.failures.isEmpty }

        XCTAssertEqual(failures.map(\.count), [1])
        XCTAssertTrue(panels.isEmpty)
    }

    func testFailureMessageAppearsOnTheGivenScreenWithTheCount() throws {
        let screen = try XCTUnwrap(NSScreen.screens.last)
        func toast() -> NSWindow? { NSApp.windows.first { $0 is ToastWindow && $0.isVisible } }
        XCTAssertNil(toast())
        defer { toast()?.close() }

        for (count, message) in [
            (1, "Couldn't prepare 1 screenshot to share"),
            (2, "Couldn't prepare 2 screenshots to share"),
        ] {
            SystemSharePicker.live.reportFailure(count, screen)

            XCTAssertEqual(NSApp.windows.filter { $0 is ToastWindow && $0.isVisible }.count, 1)
            let shown = try XCTUnwrap(toast())
            // The toast for a card that could not be saved has this icon and color.
            let expected = ToastWindow(
                message: message, icon: "exclamationmark.triangle.fill", iconColor: .systemOrange, screen: screen
            )
            XCTAssertEqual(shown.frame.width, expected.frame.width, message)
            XCTAssertEqual(try snapshot(of: shown).tiffRepresentation, try snapshot(of: expected).tiffRepresentation, message)
            XCTAssertTrue(screen.frame.contains(CGPoint(x: shown.frame.midX, y: shown.frame.midY)))
        }
    }

    func testFailureMessageIsTranslatedInEveryLanguage() throws {
        let key = "Couldn't prepare %lld screenshots to share"
        let languages = Bundle.main.localizations.filter { $0 != "Base" && $0 != "en" }
        XCTAssertEqual(languages.count, 11)
        for language in languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let format = try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
            for count in [1, 2, 5] {
                let message = String(format: format, locale: Locale(identifier: language), count)
                XCTAssertTrue(message.contains("\(count)"), "\(language): \(message)")
                XCTAssertFalse(message.contains("Couldn't"), "\(language): \(message)")
            }
        }
    }

    // MARK: - While preparing (R4)

    func testSecondPressWhilePreparingIsIgnored() async throws {  // E10
        let gate = Gate()
        let window = makeWindow()
        let other = makeWindow()
        show(button("A") { self.events.append("A files"); await gate.wait(); return [] }, in: window)
        show(button("B") { self.events.append("B files"); return [] }, in: other)
        let session = SystemShareSession.shared
        XCTAssertFalse(session.isPreparing)

        try anchor(in: window).share()
        XCTAssertTrue(session.isPreparing)
        try anchor(in: window).share()
        try anchor(in: other).share()
        try await settle()
        XCTAssertTrue(session.isPreparing)
        XCTAssertEqual(events, ["A true", "A files"])

        gate.open()
        try await wait { !self.panels.isEmpty }
        try await settle()
        XCTAssertFalse(session.isPreparing)
        XCTAssertEqual(events, ["A true", "A files", "open 1"])
    }

    func testEveryButtonIsDimmedAndDisabledWhilePreparing() async throws {
        let gate = Gate()
        let window = makeWindow()
        let other = makeWindow()
        show(button("A") { await gate.wait(); return [] }, in: window)
        show(button("B") { [] }, in: other)
        let opacity = try buttonOpacity(in: window)
        XCTAssertGreaterThan(opacity, 0.9)
        XCTAssertEqual(enabled, ["A": true, "B": true])

        try anchor(in: window).share()
        try await settle()
        for window in [window, other] {
            XCTAssertLessThan(try buttonOpacity(in: window), 0.7)
            XCTAssertGreaterThan(try buttonOpacity(in: window), 0.1)
        }
        XCTAssertEqual(enabled, ["A": false, "B": false])

        gate.open()
        try await wait { !self.panels.isEmpty }
        try await settle()
        for window in [window, other] {
            XCTAssertEqual(try buttonOpacity(in: window), opacity, accuracy: 0.02)
        }
        XCTAssertEqual(enabled, ["A": true, "B": true])
        try click(in: other)
        try await wait { self.panels.count == 2 }
    }

    // MARK: - Source window gone (R5)

    func testHidingOrClosingTheWindowWhilePreparingCancelsSilently() async throws {  // E11
        for (name, hide) in [
            ("orderOut", { $0.orderOut(nil) }),
            ("close", { $0.close() }),
            // A card is hidden this way while its image is dragged out.
            ("transparent", { $0.alphaValue = 0 }),
        ] as [(String, (NSWindow) -> Void)] {
            for fails in [false, true] {
                events = []
                let gate = Gate()
                let window = makeWindow()
                show(button("A") {
                    await gate.wait()
                    if fails { throw SystemShareError(failedCount: 1) }
                    return []
                }, in: window)
                try anchor(in: window).share()
                hide(window)
                gate.open()
                try await wait { !SystemShareSession.shared.isPreparing }
                try await settle()
                XCTAssertEqual(events, ["A true", "A false"], "\(name), fails: \(fails)")
            }
        }

        events = []
        let window = makeWindow()
        show(button("B") { [] }, in: window)
        try anchor(in: window).share()
        try await wait { !self.panels.isEmpty }
        XCTAssertEqual(events, ["B true", "open 1"], "Sharing still works afterwards")
    }

    func testCardPlayingItsCloseAnimationOpensNoPanel() async throws {
        let suiteName = temporaryDefaultsSuite("SystemShareTests")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.quickAccessAutoClose = false
        let card = QuickAccessWindow(
            result: CaptureResult(
                image: try makeImage(), mode: .area, captureRect: CGRect(x: 0, y: 0, width: 8, height: 6)
            ),
            settings: settings,
            screen: try XCTUnwrap(NSScreen.main),
            shareCoordinator: nil,
            autoUpload: false
        )
        windows.append(card)
        card.show()
        try await wait { card.canFollowPointer }
        let gate = Gate()
        var visibleWhenReady = false
        SystemShareSession.shared.share(
            from: try XCTUnwrap(card.contentView),
            files: {
                await gate.wait()
                visibleWhenReady = card.isVisible && card.alphaValue > 0
                return []
            },
            onActiveChanged: { self.events.append("card \($0)") }
        )
        try await wait { gate.isWaiting }

        card.close()
        gate.open()
        try await wait { !SystemShareSession.shared.isPreparing }

        XCTAssertTrue(visibleWhenReady, "The files must be ready before the animation ends")
        XCTAssertEqual(events, ["card true", "card false"])
    }

    // MARK: - While the panel is open (R6)

    func testOpenPanelStaysWhenTheButtonAndItsWindowGoAway() async throws {
        let window = makeWindow()
        show(button("A") { [] }, in: window)
        try anchor(in: window).share()
        try await wait { !self.panels.isEmpty }

        show(Color.clear, in: window)
        try await wait { self.findAnchor(in: window) == nil }
        window.close()
        try await settle()
        XCTAssertEqual(events, ["A true", "open 1"])

        panels.first?.onEnd()
        XCTAssertEqual(events, ["A true", "open 1", "A false"])
    }

    func testSharingFromAnotherButtonReplacesTheOpenPanelAtOnce() async throws {  // E17
        let gate = Gate()
        let (windowA, windowB) = (makeWindow(), makeWindow())
        show(button("A") { [] }, in: windowA)
        show(button("B") { self.events.append("B files"); await gate.wait(); return [] }, in: windowB)
        try anchor(in: windowA).share()
        try await wait { self.panels.count == 1 }

        events = []
        try anchor(in: windowB).share()
        XCTAssertEqual(events, ["close 1", "A false", "B true"], "Replaced on press, not when ready")
        try await wait { gate.isWaiting }
        gate.open()
        try await wait { self.panels.count == 2 }
        panels.first?.onEnd()
        XCTAssertEqual(events, ["close 1", "A false", "B true", "B files", "open 2"])

        panels.last?.onEnd()
        XCTAssertEqual(events.last, "B false")
    }

    func testSharingAgainFromTheSameButtonStaysActiveUntilTheNewPanelEnds() async throws {  // E17
        let window = makeWindow()
        show(button("A") { [] }, in: window)
        try anchor(in: window).share()
        try await wait { self.panels.count == 1 }

        events = []
        try anchor(in: window).share()
        try await wait { self.panels.count == 2 }
        panels.first?.onEnd()
        XCTAssertEqual(events, ["close 1", "A false", "A true", "open 2"], "A late end of the old panel is ignored")

        panels.last?.onEnd()
        XCTAssertEqual(events, ["close 1", "A false", "A true", "open 2", "A false"])
    }

    // MARK: - Helpers

    @MainActor
    private final class Gate {
        private(set) var isWaiting = false
        private var isOpen = false
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            isWaiting = true
            if !isOpen { await withCheckedContinuation { continuation = $0 } }
        }

        func open() {
            isOpen = true
            continuation?.resume()
            continuation = nil
        }
    }

    private struct ButtonLabel: View {
        let onEnabledChanged: (Bool) -> Void
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Color.black.frame(width: 40, height: 30)
                .onChange(of: isEnabled, initial: true) { onEnabledChanged(isEnabled) }
        }
    }

    private func button(_ name: String, files: @escaping @MainActor () async throws -> [URL]) -> some View {
        SystemShareButton(files: files, onActiveChanged: { self.events.append("\(name) \($0)") }) {
            ButtonLabel { self.enabled[name] = $0 }
        }
        .buttonStyle(.plain)
        .padding(EdgeInsets(top: 20, leading: 30, bottom: 50, trailing: 60))
        .background(.white)
    }

    private func makeWindow() -> NSWindow {
        let area = NSScreen.main?.visibleFrame ?? .zero
        let window = NSWindow(
            contentRect: NSRect(x: area.minX + 80 + 160 * CGFloat(windows.count % 4), y: area.minY + 200, width: 130, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        // Lets the button sit in a subview, as in the History window.
        window.contentView = NSView()
        windows.append(window)
        window.orderFrontRegardless()
        return window
    }

    private func show(_ view: some View, in window: NSWindow) {
        guard let content = window.contentView else { return }
        content.subviews.forEach { $0.removeFromSuperview() }
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = content.bounds
        content.addSubview(hostingView)
        hostingView.layoutSubtreeIfNeeded()
    }

    private func findAnchor(in window: NSWindow) -> SystemShareAnchorView? {
        var pending = window.contentView.map { [$0] } ?? []
        while let view = pending.popLast() {
            if let anchor = view as? SystemShareAnchorView { return anchor }
            pending.append(contentsOf: view.subviews)
        }
        return nil
    }

    private func anchor(in window: NSWindow) throws -> SystemShareAnchorView {
        try XCTUnwrap(findAnchor(in: window))
    }

    /// Where `button(_:files:)` places its label, in the unflipped content view.
    private func buttonFrame(in window: NSWindow) throws -> NSRect {
        let frame = NSRect(x: 30, y: 50, width: 40, height: 30)
        XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.size, NSSize(width: 130, height: 100))
        return frame
    }

    private func click(in window: NSWindow) throws {
        let frame = try buttonFrame(in: window)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: frame.midX, y: frame.midY), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
        }
    }

    private func snapshot(of window: NSWindow) throws -> NSBitmapImageRep {
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        return bitmap
    }

    /// How dark the black label is on its white background.
    private func buttonOpacity(in window: NSWindow) throws -> CGFloat {
        let content = try XCTUnwrap(window.contentView)
        let bitmap = try snapshot(of: window)
        let frame = try buttonFrame(in: window)
        let scale = CGFloat(bitmap.pixelsWide) / content.bounds.width
        let color = try XCTUnwrap(bitmap.colorAt(
            x: Int(frame.midX * scale), y: Int((content.bounds.height - frame.midY) * scale)
        )?.usingColorSpace(.deviceRGB))
        return 1 - color.redComponent
    }

    private func makeImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 32,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }

    private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(100))
    }
}
