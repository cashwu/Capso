import AppKit
import CaptureKit
import ImageIO
import SharedKit
import ShareKit
import SwiftUI
import XCTest
@testable import Capso

/// System share from the screenshot card. The picker is replaced, so no real share panel opens.
@MainActor
final class QuickAccessSystemShareTests: XCTestCase {
    private struct Panel {
        let files: [URL]
        let onEnd: @MainActor () -> Void
    }

    private var panels: [Panel] = []
    private var failedCounts: [Int] = []
    private var originalPicker: SystemSharePicker?
    private var suiteName = ""
    private var settings: AppSettings!
    private var coordinator: CaptureCoordinator!
    /// Starts the name of every file these tests write.
    private let filePrefix = "SystemShareTest-\(UUID().uuidString)"

    override func setUp() async throws {
        originalPicker = SystemShareSession.shared.picker
        SystemShareSession.shared.picker = SystemSharePicker(
            present: { [unowned self] files, _, _, onEnd in
                panels.append(Panel(files: files, onEnd: onEnd))
                // The real panel also reports its end when it is closed from code.
                return { onEnd() }
            },
            reportFailure: { [unowned self] count, _ in failedCounts.append(count) }
        )
        suiteName = temporaryDefaultsSuite("QuickAccessSystemShareTests")
        settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        settings.quickAccessAutoClose = false
        settings.screenshotFilenameTemplate = filePrefix
        coordinator = CaptureCoordinator(settings: settings)
    }

    override func tearDown() async throws {
        panels.forEach { $0.onEnd() }
        try await wait { !SystemShareSession.shared.isPreparing }
        coordinator.closeAllQuickAccess()
        try await pause(0.5)
        if let originalPicker { SystemShareSession.shared.picker = originalPicker }
        coordinator = nil
        settings = nil
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        writtenFiles().forEach { try? FileManager.default.removeItem(at: $0) }
    }

    // MARK: - Shared file

    func testSharesTheSameFileAsDraggingInTheExportFormat() async throws {  // R1
        settings.screenshotOutputFormat = .jpeg
        let card = try await showCard()

        try share(card)
        let file = try await openedPanelFile()

        XCTAssertEqual(file.lastPathComponent, "\(filePrefix).jpeg")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.jpeg")
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width, 8)
        XCTAssertEqual(try XCTUnwrap(find(DragSourceNSView.self, in: card)).fileURLProvider(), file)
    }

    func testSharingBeforeTheFileIsReadyWaitsForItWithoutBlocking() async throws {  // R4
        let card = coordinator.showQuickAccess(
            for: result(try makeNoise(width: 4000, height: 3000)), entryID: UUID(), autoUpload: false
        )
        try await wait { self.find(SystemShareAnchorView.self, in: card) != nil && self.isShown(card) }
        XCTAssertTrue(writtenFiles().isEmpty, "The file must still be on its way")

        try share(card)
        var longestBlock: TimeInterval = 0
        while SystemShareSession.shared.isPreparing {
            let start = Date()
            try await Task.sleep(for: .milliseconds(5))
            longestBlock = max(longestBlock, Date().timeIntervalSince(start))
        }

        let file = try await openedPanelFile()
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: file.path))
        XCTAssertEqual(writtenFiles().map(\.lastPathComponent), [file.lastPathComponent], "Prepared once")
        XCTAssertLessThan(longestBlock, 0.3, "Encoding on the main thread takes about a second")
    }

    func testSharingWritesTheFileAgainWhenItIsGone() async throws {
        let card = try await showCard()
        try writtenFiles().forEach { try FileManager.default.removeItem(at: $0) }

        try share(card)

        let file = try await openedPanelFile()
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: file.path))
    }

    func testImageThatCannotBeWrittenIsReportedAndOpensNoPanel() async throws {  // R3
        settings.screenshotOutputFormat = .jpeg
        // JPEG allows at most 65,535 pixels per side.
        let card = coordinator.showQuickAccess(
            for: result(try makeImage(width: 70_000, height: 2)), entryID: UUID(), autoUpload: false
        )
        try await pause(0.6)

        try share(card)
        try await wait { !self.failedCounts.isEmpty }

        XCTAssertEqual(failedCounts, [1])
        XCTAssertTrue(panels.isEmpty)
        XCTAssertTrue(card.canFollowPointer)
    }

    func testOnlyTheSharedCardLeavesItsFileWhenClosed() throws {  // E9
        weak var sharedCard: QuickAccessWindow?
        weak var otherCard: QuickAccessWindow?
        // A card removes its file when it is released, so nothing here may keep it.
        try autoreleasepool {
            let shared = coordinator.showQuickAccess(for: result(try makeImage()), entryID: UUID(), autoUpload: false)
            runLoop { self.writtenFiles().count == 1 }
            let other = coordinator.showQuickAccess(for: result(try makeImage()), entryID: UUID(), autoUpload: false)
            (sharedCard, otherCard) = (shared, other)
            runLoop { shared.canFollowPointer && other.canFollowPointer && self.writtenFiles().count == 2 }
            try share(shared)
            runLoop { !self.panels.isEmpty }
            panels.last?.onEnd()
            shared.onClose?()
            other.onClose?()
        }
        runLoop { sharedCard == nil && otherCard == nil }
        runLoop { self.writtenFiles().count == 1 }

        XCTAssertEqual(writtenFiles().map(\.lastPathComponent), panels.first?.files.map(\.lastPathComponent))
    }

    func testOldFileIsKeptAfterSharingWhenAnotherCardAppears() async throws {  // E19
        let card = try await showCard()
        let file = try XCTUnwrap(writtenFiles().first)
        try setAge(hours: 25, of: file)

        try share(card)
        let sharedFile = try await openedPanelFile()
        XCTAssertEqual(sharedFile.lastPathComponent, file.lastPathComponent)
        // Not handed over, so the next card's cleanup removes it.
        let stale = file.deletingLastPathComponent().appendingPathComponent("\(filePrefix)-stale.png")
        try Data([1]).write(to: stale)
        try setAge(hours: 25, of: stale)
        // Another name, so the new card cannot put its file where a removed one was.
        settings.screenshotFilenameTemplate = "\(filePrefix)-next"
        _ = try await showCard()

        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: sharedFile.path))
    }

    func testSharesItsOwnImageAfterAnotherCardTookOverItsFileName() async throws {  // R1
        let card = try await showCard()
        let ownFile = try XCTUnwrap(writtenFiles().first)
        // The file name has no date, so the next card reuses the name of the pruned file.
        try setAge(hours: 25, of: ownFile)
        let other = coordinator.showQuickAccess(
            for: result(try makeImage(width: 20, height: 6)), entryID: UUID(), autoUpload: false
        )
        try await wait { other.canFollowPointer && (try? self.pixelWidth(of: ownFile)) == 20 }

        try share(card)

        let sharedFile = try await openedPanelFile()
        XCTAssertEqual(try pixelWidth(of: sharedFile), 8)
    }

    func testClosingAnOlderCardKeepsTheFileThatTookOverItsName() throws {  // R2
        weak var olderCard: QuickAccessWindow?
        try autoreleasepool {
            let older = coordinator.showQuickAccess(for: result(try makeImage()), entryID: UUID(), autoUpload: false)
            olderCard = older
            runLoop { self.writtenFiles().count == 1 && older.canFollowPointer }
            runLoop(for: 0.1)
            try FileManager.default.removeItem(at: try XCTUnwrap(writtenFiles().first))
            let newer = coordinator.showQuickAccess(for: result(try makeImage()), entryID: UUID(), autoUpload: false)
            runLoop { self.writtenFiles().count == 1 && newer.canFollowPointer }
            runLoop(for: 0.1)
            try share(newer)
            runLoop { !self.panels.isEmpty }
            older.onClose?()
        }
        runLoop { olderCard == nil }
        runLoop(for: 0.2)

        let sharedFile = try XCTUnwrap(panels.first?.files.first)
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: sharedFile.path))
    }

    func testClosingADraggedCardWhileItsLostFileIsRewrittenKeepsTheOtherCardsFile() throws {  // R2
        weak var draggedCard: QuickAccessWindow?
        try autoreleasepool {
            let dragged = coordinator.showQuickAccess(
                for: result(try makeNoise(width: 6000, height: 5000)), entryID: UUID(), autoUpload: false
            )
            draggedCard = dragged
            runLoop { self.find(DragSourceNSView.self, in: dragged) != nil }
            // Dragging before the file is ready writes it on the spot.
            let file = try XCTUnwrap(find(DragSourceNSView.self, in: dragged)?.fileURLProvider())
            runLoop { dragged.canFollowPointer }
            runLoop(for: 3)
            XCTAssertEqual(writtenFiles().map(\.lastPathComponent), [file.lastPathComponent])
            try FileManager.default.removeItem(at: file)
            let other = coordinator.showQuickAccess(for: result(try makeImage()), entryID: UUID(), autoUpload: false)
            runLoop { self.writtenFiles().count == 1 && other.canFollowPointer }
            runLoop(for: 0.1)
            try share(other)
            runLoop { !self.panels.isEmpty }

            try share(dragged)
            dragged.onClose?()
        }
        runLoop { draggedCard == nil }
        XCTAssertTrue(SystemShareSession.shared.isPreparing, "The file must not be ready yet")
        runLoop { !SystemShareSession.shared.isPreparing }

        XCTAssertEqual(panels.count, 1)
        let sharedFile = try XCTUnwrap(panels.first?.files.first)
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: sharedFile.path))
    }

    // MARK: - Auto-dismiss (R8)

    func testCardWaitsForThePanelToEndBeforeItAutoCloses() async throws {  // E7
        enableAutoClose()
        let card = try await showCard()
        try share(card)
        _ = try await openedPanelFile()

        try await pause(1.6)
        XCTAssertTrue(isShown(card))
        XCTAssertFalse(card.canFollowPointer)

        panels.last?.onEnd()
        XCTAssertTrue(card.canFollowPointer)
        try await pause(0.6)
        XCTAssertTrue(isShown(card), "The full interval starts over")
        try await wait { !self.coordinator.hasQuickAccess }
    }

    func testSecondPressWhilePreparingKeepsTheCardOpen() async throws {  // E10
        enableAutoClose()
        let card = try await showCard()

        try share(card)
        XCTAssertTrue(SystemShareSession.shared.isPreparing)
        try share(card)
        _ = try await openedPanelFile()
        try await pause(1.6)

        XCTAssertEqual(panels.count, 1)
        XCTAssertTrue(isShown(card))
    }

    func testEndOfSharingDoesNotCloseTheCardUnderASavePanel() async throws {  // E15
        enableAutoClose()
        let card = try await showCard()
        try share(card)
        _ = try await openedPanelFile()

        card.suspendAutoDismiss()
        panels.last?.onEnd()
        try await pause(1.6)
        XCTAssertTrue(isShown(card))

        card.resumeAutoDismiss()
        try await wait { !self.coordinator.hasQuickAccess }
    }

    func testEndOfASavePanelDoesNotCloseTheCardWhileSharing() async throws {
        enableAutoClose()
        let card = try await showCard()
        try share(card)
        _ = try await openedPanelFile()

        card.suspendAutoDismiss()
        card.resumeAutoDismiss()
        try await pause(1.6)

        XCTAssertTrue(isShown(card))
    }

    func testSharingAnotherCardLetsTheFirstOneAutoClose() async throws {  // E17
        enableAutoClose()
        let first = try await showCard()
        try share(first)
        _ = try await openedPanelFile()
        let second = try await showCard()

        try share(second)
        try await wait { self.panels.count == 2 }
        XCTAssertNotEqual(panels[0].files, panels[1].files)
        XCTAssertTrue(isShown(first))
        try await pause(1.6)

        XCTAssertFalse(isShown(first))
        XCTAssertTrue(isShown(second))
    }

    func testSharingTheSameCardAgainKeepsItOpenUntilTheNewPanelEnds() async throws {  // E17
        enableAutoClose()
        let card = try await showCard()
        try share(card)
        _ = try await openedPanelFile()

        try share(card)
        try await wait { self.panels.count == 2 }
        panels.first?.onEnd()
        try await pause(1.6)
        XCTAssertTrue(isShown(card))

        panels.last?.onEnd()
        try await wait { !self.coordinator.hasQuickAccess }
    }

    // MARK: - Closing while preparing

    func testClosingTheCardWhilePreparingOpensNoPanel() async throws {  // E18
        let card = try await showCard()

        try share(card)
        card.onClose?()
        try await wait { !SystemShareSession.shared.isPreparing }
        XCTAssertTrue(isShown(card), "The file must be ready before the close animation ends")
        try await pause(0.6)

        XCTAssertTrue(panels.isEmpty)
        XCTAssertTrue(failedCounts.isEmpty)
    }

    func testFileReadyAfterTheCardIsGoneIsRemoved() throws {
        let image = try makeNoise(width: 6000, height: 5000)
        weak var closedCard: QuickAccessWindow?
        try autoreleasepool {
            let card = coordinator.showQuickAccess(for: result(image), entryID: UUID(), autoUpload: false)
            closedCard = card
            runLoop { self.find(SystemShareAnchorView.self, in: card) != nil }
            try share(card)
            card.onClose?()
        }
        runLoop { closedCard == nil }
        XCTAssertTrue(SystemShareSession.shared.isPreparing, "The file must not be ready yet")
        runLoop { !SystemShareSession.shared.isPreparing }
        runLoop(for: 1)

        XCTAssertEqual(writtenFiles(), [])
        XCTAssertTrue(panels.isEmpty)
        XCTAssertTrue(failedCounts.isEmpty)
    }

    // MARK: - Layout and text

    func testToolbarsFitTheCard() throws {  // E13
        for shareCoordinator in [nil, ShareCoordinator(destination: UnusedDestination())] {
            let buttonCount: CGFloat = shareCoordinator == nil ? 7 : 8  // with the overflow menu

            let toolbar = NSHostingView(rootView: try view(.default, shareCoordinator).toolbar).fittingSize
            XCTAssertGreaterThan(toolbar.width, buttonCount * 29)
            XCTAssertLessThanOrEqual(toolbar.width, QuickAccessCardSize.default.thumbnailSize.width)
            XCTAssertLessThanOrEqual(toolbar.height, 34)

            let compact = NSHostingView(rootView: try view(.small, shareCoordinator).compactToolbar).fittingSize
            XCTAssertGreaterThan(compact.width, 4 * 29)
            // The close button is 24 pt wide, 3 pt from the trailing edge.
            XCTAssertLessThanOrEqual(compact.width, QuickAccessCardSize.small.thumbnailSize.width - 27)
            XCTAssertLessThanOrEqual(compact.height, QuickAccessCardSize.small.thumbnailSize.height)
        }
    }

    func testBothCardSizesHaveTheShareButton() async throws {  // R7
        for size in QuickAccessCardSize.allCases {
            settings.quickAccessCardSize = size
            let card = try await showCard()
            XCTAssertEqual(card.cardSize, size)
            XCTAssertNotNil(find(SystemShareAnchorView.self, in: card), "\(size)")
            coordinator.closeAllQuickAccess()
        }
    }

    func testButtonTextIsTranslatedInEveryLanguage() throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" && $0 != "en" }
        XCTAssertEqual(languages.count, 11)
        for language in languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in ["Share", "Share screenshot with AirDrop, Messages, or other apps"] {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: nil, table: nil), key, language)
            }
        }
    }

    // MARK: - Helpers

    private struct UnusedDestination: ShareDestination {
        func publicURL(for key: String) -> URL? { URL(fileURLWithPath: key) }
        func upload(file: URL, key: String, contentType: String, events: UploadEvents) async throws -> URL { throw URLError(.unsupportedURL) }
        func delete(key: String) async throws {}
        func validateConfig() async throws {}
    }

    private func enableAutoClose() {
        settings.quickAccessAutoClose = true
        settings.quickAccessAutoCloseInterval = 1
    }

    /// A card whose entrance animation and file are both finished. Hovering stops the
    /// auto-dismiss timer until the share starts, whatever the animation takes.
    private func showCard() async throws -> QuickAccessWindow {
        let earlierFiles = Set(writtenFiles())
        let card = coordinator.showQuickAccess(for: result(try makeImage()), entryID: UUID(), autoUpload: false)
        card.pointerLocation = { NSPoint(x: -100_000, y: -100_000) }
        try hover(card, true)
        try await wait { card.canFollowPointer && !Set(self.writtenFiles()).isSubset(of: earlierFiles) }
        // The card learns about the file on the main actor, after it is written.
        try await pause(0.1)
        return card
    }

    private func hover(_ card: QuickAccessWindow, _ hovering: Bool) throws {
        try XCTUnwrap(card.contentView as? NSHostingView<QuickAccessView>).rootView.onHoverChanged(hovering)
    }

    /// Presses the button, then moves the pointer off the card, as on the way to the panel.
    private func share(_ card: QuickAccessWindow) throws {
        try XCTUnwrap(find(SystemShareAnchorView.self, in: card)).share()
        try hover(card, false)
    }

    private func openedPanelFile() async throws -> URL {
        try await wait { !self.panels.isEmpty }
        let files = try XCTUnwrap(panels.last).files
        XCTAssertEqual(files.count, 1)
        return try XCTUnwrap(files.first)
    }

    private func isShown(_ card: QuickAccessWindow) -> Bool {
        card.isVisible && card.alphaValue > 0
    }

    private func writtenFiles() -> [URL] {
        let directory = QuickAccessDragFileStore().directory
        let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.lastPathComponent.hasPrefix(filePrefix) }
    }

    private func pixelWidth(of file: URL) throws -> Int {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)).width
    }

    private func setAge(hours: Double, of file: URL) throws {
        let date = Date().addingTimeInterval(-hours * 3600)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    private func find<T: NSView>(_ type: T.Type, in window: NSWindow) -> T? {
        var pending = window.contentView.map { [$0] } ?? []
        while let view = pending.popLast() {
            if let match = view as? T { return match }
            pending.append(contentsOf: view.subviews)
        }
        return nil
    }

    private func view(_ cardSize: QuickAccessCardSize, _ shareCoordinator: ShareCoordinator?) throws -> QuickAccessView {
        QuickAccessView(
            cardSize: cardSize, thumbnail: NSImage(), captureImage: try makeImage(), pixelScale: 1,
            dimensions: "8×6", capturedAt: Date(), sourceAppName: nil, sourceWindowTitle: nil,
            screenshotOutput: settings.screenshotOutputOptions, screenshotFilenameTemplate: filePrefix,
            targetLanguageDisplay: nil, shareCoordinator: shareCoordinator, autoUpload: false,
            uploadHandle: UploadRegistry.Handle(), onUploadSucceeded: nil, onCopy: {}, onSave: {}, onSaveAs: {}, onAnnotate: {}, onOCR: {},
            onTranslate: {}, onPin: {}, onPreview: {}, onDragStarted: {}, onDragEnded: { _ in },
            onSystemShareActiveChanged: { _ in }, onHoverChanged: { _ in }, onClose: {}, onExpand: {}
        )
    }

    private func result(_ image: CGImage) -> CaptureResult {
        CaptureResult(image: image, mode: .area, captureRect: CGRect(x: 100, y: 100, width: 640, height: 480))
    }

    private func makeImage(width: Int = 8, height: Int = 6) throws -> CGImage {
        try makeImage(width: width, height: height, data: Data(repeating: 128, count: width * height * 4))
    }

    /// Slow to encode because it does not compress.
    private func makeNoise(width: Int, height: Int) throws -> CGImage {
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        return try makeImage(width: width, height: height, data: data)
    }

    private func makeImage(width: Int, height: Int, data: Data) throws -> CGImage {
        try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: try XCTUnwrap(CGDataProvider(data: data as CFData)),
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    /// For tests that need a closed card released, which does not happen inside an async test.
    private func runLoop(until condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out", file: file, line: line) }
            runLoop(for: 0.01)
        }
    }

    private func runLoop(for seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}
