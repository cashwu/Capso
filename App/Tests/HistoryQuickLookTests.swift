import AppKit
import HistoryKit
import Quartz
import SharedKit
import SwiftUI
import XCTest
@testable import Capso

/// The preview Space opens in History, and changing what it shows with the arrow keys. The preview
/// panel and the share picker are replaced, so neither opens for real.
@MainActor
final class HistoryQuickLookTests: XCTestCase {
    /// Stands in for the system preview panel and counts what the history asks of it.
    @MainActor
    private final class Preview {
        var isVisible = false
        var opens = 0

        var panel: HistoryQuickLookPanel {
            HistoryQuickLookPanel(
                isVisible: { [unowned self] in isVisible },
                open: { [unowned self] in isVisible = true; opens += 1 },
                reload: {},
                close: { [unowned self] in isVisible = false }
            )
        }
    }

    private enum Key {
        case left, right, up, down, space, delete, escape, tab
    }

    private var preview: Preview!
    private var historyWindow: HistoryWindow?
    private var window: NSWindow!
    private var sharedFiles: [[URL]] = []
    private var originalPicker: SystemSharePicker?
    private var directory: URL!
    private var store: HistoryStore!
    private var settings: AppSettings!
    private var coordinator: HistoryCoordinator!
    private var suiteName = ""
    private let filePrefix = "HistoryQuickLookTest-\(UUID().uuidString)"
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    /// The captures in the grid, in its order: `captures[0]` is item 1 of the examples.
    private var captures: [HistoryEntry] = []

    override func setUp() async throws {
        originalPicker = SystemShareSession.shared.picker
        SystemShareSession.shared.picker = SystemSharePicker(
            present: { [unowned self] files, _, _, onEnd in
                sharedFiles.append(files)
                onEnd()
                return {}
            },
            reportFailure: { _, _ in XCTFail("A selected original is missing") }
        )
        suiteName = temporaryDefaultsSuite("HistoryQuickLookTests")
        settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        settings.screenshotFilenameTemplate = filePrefix
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryQuickLookTests.\(UUID().uuidString)", isDirectory: true)
        store = try HistoryStore(directory: directory)
        coordinator = HistoryCoordinator(settings: settings, store: store)
        preview = Preview()
    }

    override func tearDown() async throws {
        try await wait { !SystemShareSession.shared.isPreparing }
        if let originalPicker { SystemShareSession.shared.picker = originalPicker }
        window?.close()
        window = nil
        historyWindow = nil
        coordinator = nil
        store = nil
        settings = nil
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
        let shareFolder = QuickAccessDragFileStore().directory.deletingLastPathComponent()
            .appendingPathComponent("SystemShareFiles")
        let files = (try? FileManager.default.contentsOfDirectory(at: shareFolder, includingPropertiesForKeys: nil)) ?? []
        files.filter { $0.lastPathComponent.hasPrefix(filePrefix) }.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    // MARK: - Moving in the preview

    func testArrowInThePreviewShowsTheNextCaptureAndSelectsOnlyIt() async throws {  // E1, R1, R4
        try await openPreview(on: 3)

        XCTAssertTrue(pressInPreview(.right))

        try await waitForPreview(of: 4)
        try await assertSelection([4])
        XCTAssertTrue(preview.isVisible)
    }

    func testUpAndDownMoveByARow() async throws {  // E2, R2
        try await openPreview(on: 3)

        pressInPreview(.down)
        try await waitForPreview(of: 7)
        pressInPreview(.up)
        try await waitForPreview(of: 3)
    }

    func testTheGridScrollsToTheShownCapture() async throws {  // R1
        try await openPreview(on: 3)
        // All rows fit in the default height.
        window.setContentSize(NSSize(width: 940, height: 420))
        try await settle()
        let scrollView = try XCTUnwrap(gridScrollView)
        XCTAssertGreaterThan(try XCTUnwrap(scrollView.documentView).frame.height, scrollView.contentView.bounds.height)
        let top = scrollView.contentView.bounds.minY

        pressInPreview(.down)
        pressInPreview(.down)

        try await waitForPreview(of: 10)
        try await wait { scrollView.contentView.bounds.minY > top }
    }

    func testArrowsStopAtTheFirstAndLastCapture() async throws {  // E3, R2
        try await openPreview(on: 1)
        XCTAssertTrue(pressInPreview(.left))
        try await settle()
        XCTAssertEqual(previewedURL, originalURL(of: 1))
        XCTAssertTrue(preview.isVisible)
        try await assertSelection([1])

        press(.space)
        try await move(to: 10)
        press(.space)
        try await waitForPreview(of: 10)
        XCTAssertTrue(pressInPreview(.right))
        try await settle()
        XCTAssertEqual(previewedURL, originalURL(of: 10))
        try await assertSelection([10])
        XCTAssertTrue(preview.isVisible)
    }

    func testArrowLeavesAMultipleSelectionFromTheShownCapture() async throws {  // E5, R3, R4
        try await showWindow()
        try await move(to: 3)
        press(.right, shift: true)
        press(.right, shift: true)
        press(.space)
        try await waitForPreview(of: 5)

        pressInPreview(.right)

        try await waitForPreview(of: 6)
        try await assertSelection([6])
    }

    func testShiftArrowInThePreviewAddsToTheSelection() async throws {  // E6, R4
        try await openPreview(on: 3)

        pressInPreview(.right, shift: true)

        try await waitForPreview(of: 4)
        try await assertSelection([3, 4])
    }

    func testArrowInTheHistoryWindowAlsoMovesThePreview() async throws {  // E8, R1
        try await openPreview(on: 3)

        press(.right)

        try await waitForPreview(of: 4)
    }

    func testOtherKeysInThePreviewAreLeftToIt() async throws {  // E14, R8
        try await openPreview(on: 3)
        var alerts = 0
        // A wrongly passed Delete would ask to delete; answer it so the test can go on.
        let dismisser = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard NSApp.modalWindow != nil else { return }
                alerts += 1
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(dismisser, forMode: .common)
        defer { dismisser.invalidate() }

        XCTAssertFalse(pressInPreview(.delete))
        XCTAssertFalse(pressInPreview(.space))
        try await settle()

        XCTAssertEqual(alerts, 0)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(previewedURL, originalURL(of: 3))
        try await assertSelection([3])
    }

    func testEscapeInTheHistoryWindowClosesThePreview() async throws {  // E21, R9
        try await openPreview(on: 3)
        // A click in the grid leaves the history window with the keys.
        try clickCard(4)
        try await waitForPreview(of: 4)

        press(.escape)

        try await wait { !self.preview.isVisible }
        try await assertSelection([4])
    }

    // MARK: - Following the selection

    func testClickingAnotherCaptureChangesThePreviewWithoutReopeningIt() async throws {  // E7, R5
        try await openPreview(on: 3)

        try clickCard(1)

        try await waitForPreview(of: 1)
        XCTAssertEqual(preview.opens, 1)
    }

    func testChangingTheSelectionDoesNotOpenThePreview() async throws {  // E10, R5
        try await showWindow()
        try await move(to: 3)
        press(.right)
        try clickCard(2)
        try await settle()

        XCTAssertEqual(preview.opens, 0)
        XCTAssertNil(previewedURL)
    }

    func testDeletingTheShownCaptureShowsTheAnchorlessSelection() async throws {  // E17, R3, R5
        try await showWindow()
        try await move(to: 2)
        press(.right, shift: true)
        press(.space)
        try await waitForPreview(of: 3)

        coordinator.deleteEntry(captures[2])

        try await waitForPreview(of: 2)
        pressInPreview(.right)
        try await waitForPreview(of: 4)
    }

    // MARK: - Closing

    func testMovingToAMissingOriginalClosesThePreview() async throws {  // E9, R6, R7
        try addCaptures()
        try FileManager.default.removeItem(at: originalURL(of: 4))
        try await openPreview(on: 3)

        pressInPreview(.right)

        try await wait { !self.preview.isVisible }
        // Item 4 can't be shared to read the selection, so the next arrow shows where it stayed.
        press(.right)
        press(.space)
        try await waitForPreview(of: 5)
        XCTAssertTrue(preview.isVisible)
    }

    func testSpaceDoesNotOpenAMissingOriginal() async throws {  // E19, R7
        try addCaptures()
        try FileManager.default.removeItem(at: originalURL(of: 4))
        try await showWindow()
        try await move(to: 3)
        press(.right, shift: true)

        press(.space)
        try await settle()

        XCTAssertEqual(preview.opens, 0)
    }

    func testChangingTheFilterToOneWithoutTheCaptureClosesThePreview() async throws {  // E11, R6
        try await openPreview(on: 3)

        coordinator.setFilter(.recordings)

        try await wait { !self.preview.isVisible }
    }

    func testEnteringOrLeavingAPDFCollectionClosesThePreview() async throws {  // E13, R6
        let collection = try addCollection(pages: 2)
        // Without the collection cards above the captures, which would move the first row.
        coordinator.setFilter(.screenshots)
        try await openPreview(on: 3)

        coordinator.openCollection(collection)
        try await wait { !self.preview.isVisible }

        try await settle()
        try clickCard(1)
        press(.space)
        try await wait { self.preview.isVisible }
        coordinator.closeCollection()
        try await wait { !self.preview.isVisible }
    }

    func testHidingClosingOrMinimizingTheHistoryClosesThePreview() async throws {  // E20, R6
        try await openPreview(on: 3)
        historyWindow?.toggle()
        XCTAssertFalse(preview.isVisible, "Hidden")

        historyWindow?.show()
        try await settle()
        try clickCard(3)
        press(.space)
        try await wait { self.preview.isVisible }
        window.performClose(nil)
        XCTAssertFalse(preview.isVisible, "Closed")

        historyWindow?.show()
        try await settle()
        try clickCard(3)
        press(.space)
        try await wait { self.preview.isVisible }
        window.miniaturize(nil)
        try await wait { !self.preview.isVisible }
        window.deminiaturize(nil)
    }

    // MARK: - PDF collections

    func testArrowInThePreviewTurnsThePageOfACollection() async throws {  // E12, R1
        let collection = try addCollection(pages: 3)
        let pages = try store.fetchCollectionEntries(collectionID: collection)
        try await showWindow()
        coordinator.openCollection(collection)
        try await settle()
        try clickCard(1)
        press(.space)
        try await wait { self.previewedURL == self.originalURL(of: pages[0]) }

        pressInPreview(.right)
        try await wait { self.previewedURL == self.originalURL(of: pages[1]) }

        // Delete removes the selection from the collection, so only page 2 may go.
        press(.delete)
        try await wait { self.coordinator.activeCollectionEntries.count == 2 }
        XCTAssertEqual(coordinator.activeCollectionEntries.map(\.id), [pages[0].id, pages[2].id])
        // Removing pages leaves nothing selected, which closes the preview (R6).
        try await wait { !self.preview.isVisible }
    }

    func testEscapeInACollectionClosesOnlyThePreview() async throws {  // E21, R9
        let collection = try addCollection(pages: 2)
        try await showWindow()
        coordinator.openCollection(collection)
        try await settle()
        try clickCard(1)
        press(.space)
        try await wait { self.preview.isVisible }

        press(.escape)
        try await wait { !self.preview.isVisible }
        XCTAssertEqual(coordinator.activeCollectionID, collection)

        press(.escape)
        try await wait { self.coordinator.activeCollectionID == nil }
    }

    // MARK: - Keys stay with the grid

    func testTabDoesNotTakeSpaceAwayFromTheGrid() async throws {  // space-saves E1, R1
        var savePanels: [String] = []
        coordinator.savePanelPresentation = SavePanelPresentation(
            schedule: { $0() }, chooseURL: { savePanels.append($0.nameFieldStringValue); return nil }
        )
        try await showKeyWindow()

        // The first stop after the grid was the Export button of the day above it. Control-Tab and
        // Option-Tab moved the keys too.
        for (shift, also) in [(false, []), (true, []), (false, [.control]), (false, [.option])] as [(Bool, NSEvent.ModifierFlags)] {
            // The click gives the grid the keys again, so each Tab starts there.
            try await move(to: 3)
            XCTAssertTrue(window.isKeyWindow, "Tab would not move the keys")
            press(.tab, shift: shift, also: also)
            try await settle()
            press(.space)
            try await waitForPreview(of: 3)
            press(.space)
            try await wait { !self.preview.isVisible }
        }

        XCTAssertEqual(savePanels, [])
    }

    func testSpaceInTheSearchFieldTypesASpace() async throws {
        try await showWindow()
        try await move(to: 3)
        let find = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "f", charactersIgnoringModifiers: "f",
            isARepeat: false, keyCode: 3
        ))
        XCTAssertTrue(window.performKeyEquivalent(with: find))
        try await wait { self.window.firstResponder is NSTextView }

        press(.space)

        try await wait { self.coordinator.searchText == " " }
        XCTAssertEqual(preview.opens, 0)
    }

    func testArrowsMoveThePreviewAfterTab() async throws {  // space-saves E2, R1
        try await showKeyWindow()
        try await move(to: 3)
        press(.space)
        try await waitForPreview(of: 3)

        XCTAssertTrue(window.isKeyWindow, "Tab would not move the keys")
        press(.tab)
        try await settle()
        press(.right)

        try await waitForPreview(of: 4)
    }

    func testTheGridHasTheKeysWhenTheWindowOpens() async throws {  // space-saves E4, R3
        coordinator.setFilter(.screenshots)
        try await showKeyWindow()

        // Space would press the first filter button, All, if that had the keys.
        press(.space)
        try await settle()
        XCTAssertEqual(coordinator.currentFilter, .screenshots)

        press(.right)
        press(.space)
        try await waitForPreview(of: 1)
    }

    func testTabDoesNotTakeSpaceAwayFromTheGridOfACollection() async throws {  // space-saves E1, R1
        let collection = try addCollection(pages: 2)
        let pages = try store.fetchCollectionEntries(collectionID: collection)
        try await showKeyWindow()
        coordinator.openCollection(collection)
        try await settle()
        try clickCard(1)
        try await settle()

        XCTAssertTrue(window.isKeyWindow, "Tab would not move the keys")
        press(.tab)
        try await settle()
        press(.space)

        try await wait { self.previewedURL == self.originalURL(of: pages[0]) }
        XCTAssertEqual(coordinator.activeCollectionID, collection)
    }

    /// However the keys get to a button (coming back from another app can put them on Export at the
    /// top), Space previews rather than pressing it.
    func testSpacePreviewsWhenAButtonHasTheKeys() async throws {  // space-saves E6, R4
        var savePanels: [String] = []
        coordinator.savePanelPresentation = SavePanelPresentation(
            schedule: { $0() }, chooseURL: { savePanels.append($0.nameFieldStringValue); return nil }
        )
        try await showKeyWindow()
        try await move(to: 3)
        let grid = window.firstResponder
        window.selectNextKeyView(nil)
        try await settle()
        XCTAssertFalse(window.firstResponder === grid, "the keys should be on a button now")
        press(.space)
        try await waitForPreview(of: 3)
        XCTAssertEqual(savePanels, [])
    }
    /// Space previews even when no view has the keys, which the keys of a collection can't be moved off
    /// to a button by the key view loop.
    func testSpacePreviewsWhenNoViewOfACollectionHasTheKeys() async throws {  // space-saves E6, R4
        let collection = try addCollection(pages: 2)
        let pages = try store.fetchCollectionEntries(collectionID: collection)
        try await showKeyWindow()
        coordinator.openCollection(collection)
        try await settle()
        try clickCard(1)
        try await settle()
        window.makeFirstResponder(nil)
        try await settle()
        press(.space)

        try await wait { self.previewedURL == self.originalURL(of: pages[0]) }
        XCTAssertEqual(coordinator.activeCollectionID, collection)
    }

    /// The save panel is a sheet on the history window rather than an app-modal panel, so capture
    /// keeps working while it is open.
    func testTheSavePanelIsASheetOnTheHistoryWindow() async throws {  // space-saves E7, R5
        // Without this the panel would run modally, and the test would hang until it closed.
        guard coordinator.savePanelPresentation.begin != nil else {
            return XCTFail("The history window's save panel runs modally")
        }
        try await showWindow()
        coordinator.exportAsPDF(coordinator.entries)

        // A failure below must not leave the sheet, and with it a pending request, to later tests.
        defer { window.attachedSheet.map { window.endSheet($0, returnCode: .cancel) } }
        try await wait { self.window.attachedSheet is NSSavePanel }
        XCTAssertNil(NSApp.modalWindow, "Capso must not be modal while the panel is open")

        // Capso keeps working, so a Save As elsewhere (the Quick Access card, for one) still gets its panel.
        var otherPanels = 0
        SavePanelPresentation(schedule: { $0() }, chooseURL: { _ in otherPanels += 1; return nil })
            .present(NSSavePanel()) { _ in }
        XCTAssertEqual(otherPanels, 1)

        let sheet = try XCTUnwrap(window.attachedSheet)
        window.endSheet(sheet, returnCode: .cancel)
        try await wait { !SavePanelPresentation.isPresenting }
    }

    func testTheGridHasTheKeysWhenACollectionOpens() async throws {  // space-saves E5, R3
        let collection = try addCollection(pages: 2)
        let pages = try store.fetchCollectionEntries(collectionID: collection)
        try await showKeyWindow()

        coordinator.openCollection(collection)
        try await settle()
        press(.right)
        press(.space)

        try await wait { self.previewedURL == self.originalURL(of: pages[0]) }
        XCTAssertEqual(coordinator.activeCollectionID, collection)
    }

    func testTheGridHasTheKeysAgainAfterLeavingACollection() async throws {  // space-saves R3
        // Without the collection cards above the captures.
        coordinator.setFilter(.screenshots)
        let collection = try addCollection(pages: 2)
        try await showKeyWindow()
        coordinator.openCollection(collection)
        try await settle()

        press(.escape)
        try await wait { self.coordinator.activeCollectionID == nil }
        try await settle()
        press(.right)
        press(.space)

        try await waitForPreview(of: 1)
    }

    // MARK: - Preview item

    func testThePreviewItemIsTheSelectedAnchorElseTheFirstListedSelection() {  // E4, R3
        let entries = (0..<10).map { entry(minute: $0) }
        let ids = entries.map(\.id)
        func item(_ selected: [Int], anchor: Int?, listed: [HistoryEntry] = entries) -> UUID? {
            HistoryQuickLook.previewID(
                selection: Set(selected.map { ids[$0 - 1] }), anchorID: anchor.map { ids[$0 - 1] }, entries: listed
            )
        }

        XCTAssertEqual(item([2, 5, 9], anchor: 9), ids[8])
        XCTAssertEqual(item([2, 5], anchor: 9), ids[1])
        XCTAssertEqual(item([2, 5], anchor: 2, listed: entries.filter { $0.id != ids[1] }), ids[4])
        XCTAssertNil(item([], anchor: 3))
    }

    // MARK: - History

    private func entry(minute: Int) -> HistoryEntry {
        HistoryEntry(
            createdAt: start.addingTimeInterval(Double(minute) * 60), captureMode: .area, imageWidth: 8, imageHeight: 6,
            thumbnailFileName: "thumbnail.jpg", fullImageFileName: "capture.png", fileSize: 1
        )
    }

    private func originalURL(of entry: HistoryEntry) -> URL {
        store.entriesDirectory.appendingPathComponent(entry.id.uuidString).appendingPathComponent("capture.png")
    }

    private func originalURL(of item: Int) -> URL { originalURL(of: captures[item - 1]) }

    /// Adds a screenshot whose width tells it apart, stored as a capture is.
    private func addScreenshot(width: Int, minute: Int) throws -> HistoryEntry {
        let height = 12
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) { (pixels[index], pixels[index + 1]) = (0, 0) }
        let image = try pixels.withUnsafeMutableBytes { buffer in
            try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.makeImage())
        }
        let data = try XCTUnwrap(ImageUtilities.pngData(from: image, pixelScale: 1))
        let entry = HistoryEntry(
            createdAt: start.addingTimeInterval(Double(minute) * 60), captureMode: .area,
            imageWidth: width, imageHeight: height, sourceAppName: "Notes",
            thumbnailFileName: "thumbnail.jpg", fullImageFileName: "capture.png", fileSize: Int64(data.count)
        )
        let folder = originalURL(of: entry).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: originalURL(of: entry))
        try data.write(to: folder.appendingPathComponent("thumbnail.jpg"))
        try store.insert(entry)
        return entry
    }

    /// Ten screenshots, four to a row. Item n is 10 + n pixels wide.
    private func addCaptures() throws {
        captures = try (1...10).map { try addScreenshot(width: 10 + $0, minute: 100 - $0) }
    }

    /// A PDF collection of pages that are older than the captures in the grid.
    private func addCollection(pages: Int) throws -> UUID {
        let collection = HistoryCollection(title: "Lecture")
        try store.createCollection(collection)
        let added = try (1...pages).map { try addScreenshot(width: 40 + $0, minute: $0) }
        coordinator.addEntries(added, toCollection: collection.id)
        return collection.id
    }

    // MARK: - Window

    private func showWindow() async throws {
        if captures.isEmpty { try addCaptures() }
        let history = HistoryWindow(coordinator: coordinator, quickLookPanel: preview.panel)
        history.show()
        historyWindow = history
        window = try XCTUnwrap(NSApp.windows.first { $0 is QLPreviewPanelDelegate && $0.isVisible })
        XCTAssertEqual(window.contentView?.bounds.width, 940)
        try await settle()
    }

    /// Tab moves the keys only in the key window, so this one has to be in front. Without keyboard
    /// navigation no button takes the keys, and the tests would pass whatever the window does.
    private func showKeyWindow() async throws {
        guard NSApp.isFullKeyboardAccessEnabled else {
            throw XCTSkip("Needs keyboard navigation on in System Settings")
        }
        try await showWindow()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try await wait { self.window.isKeyWindow }
    }

    /// Selects item 1 with a click, and then `item` with the arrow keys.
    private func move(to item: Int) async throws {
        try clickCard(1)
        try await settle()
        for _ in 1..<item { press(.right) }
        try await settle()
    }

    private func openPreview(on item: Int) async throws {
        try await showWindow()
        try await move(to: item)
        press(.space)
        try await waitForPreview(of: item)
        XCTAssertEqual(preview.opens, 1)
    }

    /// Clicks a card in the first row of the grid.
    private func clickCard(_ column: Int) throws {
        let content = try XCTUnwrap(window.contentView)
        let grid = frameInWindow(try XCTUnwrap(gridScrollView))
        let stride = HistoryGridLayout(width: grid.width, largestDay: captures.count).cardWidth + HistoryGridLayout.spacing
        try click(NSPoint(x: grid.minX + 80 + Double(column - 1) * stride, y: content.bounds.height - 130))
    }

    /// Clicks even while another app is in front, where the history grid would ignore the first click.
    private func click(_ point: NSPoint) throws {
        let view = try XCTUnwrap(window.contentView?.hitTest(point))
        let method = try XCTUnwrap(class_getInstanceMethod(type(of: view), #selector(NSView.acceptsFirstMouse(for:))))
        let accept: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
        let original = method_setImplementation(method, imp_implementationWithBlock(accept))
        defer { method_setImplementation(method, original) }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
        }
    }

    private func event(_ key: Key, shift: Bool, also: NSEvent.ModifierFlags = [], windowNumber: Int) -> NSEvent {
        let (code, character): (UInt16, Int) = switch key {
        case .left: (123, NSLeftArrowFunctionKey)
        case .right: (124, NSRightArrowFunctionKey)
        case .down: (125, NSDownArrowFunctionKey)
        case .up: (126, NSUpArrowFunctionKey)
        case .space: (49, 0x20)
        case .delete: (51, 0x7F)
        case .escape: (53, 0x1B)
        case .tab: (48, 0x09)
        }
        var flags: NSEvent.ModifierFlags = shift ? [.shift] : []
        flags.formUnion(also)
        if [.left, .right, .up, .down].contains(key) { flags.formUnion([.function, .numericPad]) }
        // Shift-Tab types a back tab.
        let characters = String(Character(UnicodeScalar(key == .tab && shift ? 0x19 : character)!))
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code
        )!
    }

    /// A key the history window gets.
    private func press(_ key: Key, shift: Bool = false, also: NSEvent.ModifierFlags = []) {
        window.sendEvent(event(key, shift: shift, also: also, windowNumber: window.windowNumber))
    }

    /// A key the preview gets and offers the history window. Returns whether it was taken.
    @discardableResult
    private func pressInPreview(_ key: Key, shift: Bool = false) -> Bool {
        let delegate = window as? QLPreviewPanelDelegate
        return delegate?.previewPanel?(nil, handle: event(key, shift: shift, windowNumber: 0)) ?? false
    }

    /// What the history window hands the preview.
    private var previewedURL: URL? {
        guard let source = window as? QLPreviewPanelDataSource,
              source.numberOfPreviewItems(in: nil) == 1 else { return nil }
        return (source.previewPanel(nil, previewItemAt: 0) as? NSURL) as URL?
    }

    private func waitForPreview(of item: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await wait({ self.preview.isVisible && self.previewedURL == self.originalURL(of: item) }, file: file, line: line)
        let shown = previewedURL.flatMap { url in captures.firstIndex { originalURL(of: $0) == url } }.map { $0 + 1 }
        XCTAssertEqual(shown, item, "Open: \(preview.isVisible)", file: file, line: line)
    }

    /// The selection, read from the files the share button above the grid hands over.
    private func assertSelection(_ items: [Int], file: StaticString = #filePath, line: UInt = #line) async throws {
        let anchors = shareAnchors()
        // Only the share button above the grid; a card under the real pointer may show its own.
        let anchor = try XCTUnwrap(anchors.max { frameInWindow($0).maxY < frameInWindow($1).maxY }, file: file, line: line)
        let count = sharedFiles.count
        anchor.share()
        try await wait({ self.sharedFiles.count > count }, file: file, line: line)
        guard sharedFiles.count > count else { return }
        let widths = try sharedFiles[count].map { try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: $0))).pixelsWide }
        XCTAssertEqual(Set(widths), Set(items.map { 10 + $0 }), file: file, line: line)
    }

    /// The sidebar scrolls too, and is narrower than the grid.
    private var gridScrollView: NSScrollView? {
        scrollViews().max { $0.bounds.width < $1.bounds.width }
    }

    private func scrollViews() -> [NSScrollView] {
        var found: [NSScrollView] = []
        var pending = window.contentView.map { [$0] } ?? []
        while let view = pending.popLast() {
            if let scrollView = view as? NSScrollView { found.append(scrollView) }
            pending.append(contentsOf: view.subviews)
        }
        return found
    }

    private func frameInWindow(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }

    private func shareAnchors() -> [SystemShareAnchorView] {
        var found: [SystemShareAnchorView] = []
        var pending = window.contentView.map { [$0] } ?? []
        while let view = pending.popLast() {
            if let anchor = view as? SystemShareAnchorView { found.append(anchor) }
            pending.append(contentsOf: view.subviews)
        }
        return found
    }

    /// Lets SwiftUI apply what a key or click changed, for checks that nothing happened.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(300))
    }

    private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}
