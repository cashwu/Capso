import AppKit
import AnnotationKit
import HistoryKit
import ShareKit
import SharedKit
import SwiftUI
import XCTest
@testable import Capso

/// System share from History, and the toolbar of its cards. The picker is replaced, so no real
/// share panel opens.
@MainActor
final class HistorySystemShareTests: XCTestCase {
    private struct Panel {
        let files: [URL]
        let onEnd: @MainActor () -> Void
    }

    private var panels: [Panel] = []
    private var failedCounts: [Int] = []
    private var windows: [NSWindow] = []
    private var originalPicker: SystemSharePicker?
    private var directory: URL!
    private var store: HistoryStore!
    private var settings: AppSettings!
    private var coordinator: HistoryCoordinator!
    private var suiteName = ""
    /// Starts the name of every file these tests write.
    private let filePrefix = "HistorySystemShareTest-\(UUID().uuidString)"
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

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
        suiteName = temporaryDefaultsSuite("HistorySystemShareTests")
        settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        settings.screenshotFilenameTemplate = filePrefix
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("HistorySystemShareTests.\(UUID().uuidString)", isDirectory: true)
        store = try HistoryStore(directory: directory)
        coordinator = HistoryCoordinator(settings: settings, store: store)
    }

    override func tearDown() async throws {
        try await wait { !SystemShareSession.shared.isPreparing }
        panels.forEach { $0.onEnd() }
        if let originalPicker { SystemShareSession.shared.picker = originalPicker }
        windows.forEach { $0.close() }
        windows = []
        coordinator = nil
        store = nil
        settings = nil
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
        writtenFiles().forEach { try? FileManager.default.removeItem(at: $0) }
    }

    // MARK: - Files

    func testSeveralScreenshotsAreSharedOldestFirstInTheExportFormat() async throws {  // E1, R1, R12
        settings.screenshotOutputFormat = .jpeg
        settings.screenshotFilenameTemplate = filePrefix + " {app}"
        let older = try addScreenshot(width: 20, minute: 0, app: "Notes", pixelScale: 2)
        let newer = try addScreenshot(width: 30, minute: 1, app: "Safari")

        try await share(from: HistoryFilterBar(coordinator: coordinator, selectedEntries: [newer, older]))

        let files = try XCTUnwrap(panels.first).files
        XCTAssertEqual(files.map(\.lastPathComponent), ["\(filePrefix) Notes.jpeg", "\(filePrefix) Safari.jpeg"])
        XCTAssertEqual(try files.map(pixelWidth), [20, 30])
        XCTAssertEqual(files.map(ImagePixelScale.ofImageFile(at:)), [2, 1])
        for file in files {
            XCTAssertTrue(try Data(contentsOf: file).starts(with: [0xFF, 0xD8]), "Not a JPEG: \(file)")
        }
    }

    func testScreenshotsWithTheSameNameGetSeparateFiles() async throws {  // E1
        let entries = try (0..<3).map { try addScreenshot(width: 20 + $0, minute: $0) }

        try await share(from: HistoryFilterBar(coordinator: coordinator, selectedEntries: entries))

        let files = try XCTUnwrap(panels.first).files
        XCTAssertEqual(Set(files).count, 3)
        XCTAssertEqual(try files.map(pixelWidth), [20, 21, 22])
        XCTAssertTrue(files.allSatisfy { $0.lastPathComponent.hasPrefix(filePrefix) })
    }

    func testMissingOriginalsStopTheWholeShareAndLeaveNoFiles() async throws {  // E2, R3
        let entries = try (0..<5).map { try addScreenshot(width: 20, minute: $0) }
        for entry in [entries[1], entries[3]] {
            try FileManager.default.removeItem(at: originalURL(of: entry))
        }

        try await share(from: HistoryFilterBar(coordinator: coordinator, selectedEntries: entries))

        XCTAssertEqual(failedCounts, [2])
        XCTAssertTrue(panels.isEmpty)
        XCTAssertEqual(writtenFiles(), [])
    }

    func testUnreadableOriginalIsNotShared() async throws {  // R3
        let entry = try addScreenshot(width: 20, minute: 0)
        try Data("not an image".utf8).write(to: originalURL(of: entry))

        try await share(from: actions(for: entry))

        XCTAssertEqual(failedCounts, [1])
        XCTAssertTrue(panels.isEmpty)
    }

    func testPreparingDoesNotBlockTheMainThread() async throws {  // R4
        let entries = try (0..<3).map { try addScreenshot(width: 5000, height: 3000, minute: $0, noise: true) }
        let window = show(HistoryFilterBar(coordinator: coordinator, selectedEntries: entries))
        let clock = ContinuousClock()
        let began = clock.now
        var last = began
        var longestGap = Duration.zero

        try anchor(in: window).share()
        while panels.isEmpty, began.duration(to: clock.now) < .seconds(60) {
            try await Task.sleep(for: .milliseconds(5))
            longestGap = max(longestGap, last.duration(to: clock.now))
            last = clock.now
        }

        XCTAssertEqual(panels.first?.files.count, 3)
        let total = began.duration(to: clock.now)
        XCTAssertGreaterThan(total, .milliseconds(300), "Too fast to show anything")
        XCTAssertLessThan(longestGap, total / 4)
    }

    func testSharedFileSurvivesDeletingTheScreenshotAndClearingHistory() async throws {  // E6, R2
        let deleted = try addScreenshot(width: 20, minute: 0)
        let cleared = try addScreenshot(width: 30, minute: 1)
        // The drag files are deleted with their screenshots; the shared files must not be.
        for entry in [deleted, cleared] {
            XCTAssertNotNil(coordinator.dragFileURL(for: entry))
            try await share(from: actions(for: entry))
        }
        XCTAssertEqual(writtenFiles().count, 4)

        coordinator.deleteEntry(deleted)
        coordinator.clearAll()

        XCTAssertEqual(writtenFiles().count, 2)
        XCTAssertEqual(try panels.flatMap(\.files).map(pixelWidth), [20, 30])
    }

    func testSharedFileNeverReplacesAnOutdatedDragFile() async throws {  // E6, R2
        // Drag files are dropped after 24 hours, which frees a name that is still deleted
        // with its screenshot.
        let entries = try (0..<4).map { try addScreenshot(width: 20 + $0, minute: $0) }
        for (index, entry) in entries.enumerated() {
            let drag = try XCTUnwrap(coordinator.dragFileURL(for: entry))
            if index % 2 == 0 {
                let yesterday = Date(timeIntervalSinceNow: -25 * 3600)
                try FileManager.default.setAttributes([.modificationDate: yesterday], ofItemAtPath: drag.path)
            } else {
                try FileManager.default.removeItem(at: drag)
            }
        }
        var files: [URL] = []
        for entry in entries {
            files += try await coordinator.systemShareFiles(for: [entry])
        }

        coordinator.deleteEntry(entries[0])
        coordinator.deleteEntry(entries[1])
        coordinator.clearAll()

        XCTAssertEqual(files.map { try? pixelWidth($0) }, [20, 21, 22, 23])
    }

    func testSharedFilesAreKeptFromTheHandoverOn() async throws {  // R2
        let entries = try (0..<3).map { try addScreenshot(width: 2000, height: 1000, minute: $0, noise: true) }
        let files = try await coordinator.systemShareFiles(for: entries)

        // Old files are deleted by modification date.
        let dates = try files.map { try $0.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey]) }
        let lastWritten = try XCTUnwrap(dates.compactMap(\.creationDate).max())
        for date in dates {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(date.contentModificationDate), lastWritten)
        }
    }

    func testSharingAgainAfterAnEditSendsTheEditedImage() async throws {  // E16
        // Large enough that the edited image is still being written when it is shared.
        let entry = try addScreenshot(width: 3000, height: 2000, minute: 0)
        coordinator.loadEntries()
        try await share(from: actions(for: entry))
        let before = try XCTUnwrap(panels.last?.files.first)
        XCTAssertLessThan(try centerRed(of: before), 0.5)

        // The editor takes the focus and selects the added rectangle, so a key pressed by the user
        // meanwhile (Delete, Undo) would change what is saved.
        let inputBlocker = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown]
        ) { _ in nil }
        defer { inputBlocker.map(NSEvent.removeMonitor) }
        coordinator.editEntry(entry)
        let editor = try XCTUnwrap(NSApp.windows.compactMap { $0 as? AnnotationEditorWindow }.last { $0.isVisible })
        windows.append(editor)
        editor.document.addObject(RectangleObject(
            rect: CGRect(x: 0, y: 0, width: 3000, height: 2000),
            style: AnnotationKit.StrokeStyle(color: .red, lineWidth: 4, filled: true)
        ))
        try await Task.sleep(for: .milliseconds(300))
        // Save becomes Save As while Option is held on the real keyboard, and its panel would block the test.
        try await wait { !NSEvent.modifierFlags.contains(.option) }
        guard !NSEvent.modifierFlags.contains(.option) else { return }
        // The Save button is an icon, so its label is the name of the symbol.
        let save = try XCTUnwrap(
            accessibilityElements(in: editor).first { $0.label == "Download" }, "\(accessibilityLabels(in: editor))"
        )
        XCTAssertEqual(save.element.accessibilityPerformPress?(), true)
        try await wait { !editor.isVisible }
        XCTAssertEqual(editor.document.objects.count, 1, "The rectangle was removed before saving")

        try await share(from: actions(for: entry))
        let after = try XCTUnwrap(panels.last?.files.first)
        XCTAssertNotEqual(after, before)
        XCTAssertGreaterThan(try centerRed(of: after), 0.8)
        XCTAssertLessThan(try centerRed(of: before), 0.5, "The file already shared stays as it was")
    }

    // MARK: - Single screenshot

    func testItemButtonSharesOnlyItsScreenshot() async throws {  // E5, R9; card toolbar E4
        let entries = try (0..<3).map { try addScreenshot(width: 20 + $0, minute: $0) }
        // As in the history grid when all three are selected. The pointer is not simulated, because
        // SwiftUI ignores made-up hover events late in a full test run.
        func item(isHovered: Bool) -> NSWindow {
            show(HistoryItemView(
                entry: entries[1], coordinator: coordinator, isSelected: true, entriesForCollectionAction: entries,
                isHovered: isHovered
            ).frame(width: 165))
        }
        XCTAssertNil(findAnchor(in: item(isHovered: false)))
        let window = item(isHovered: true)

        try await share(in: window)

        XCTAssertEqual(try XCTUnwrap(panels.first).files.map(pixelWidth), [21])
    }

    func testOnlyScreenshotsOutsidePDFCollectionsHaveTheItemButton() throws {  // E4, R9
        for mode in [HistoryCaptureMode.area, .fullscreen, .window] {
            let window = show(actions(for: entry(mode: mode)))
            XCTAssertNotNil(findAnchor(in: window), "\(mode)")
            XCTAssertTrue(accessibilityLabels(in: window).contains("Share"), "\(mode)")
        }
        for mode in [HistoryCaptureMode.recording, .gif] {
            XCTAssertNil(findAnchor(in: show(actions(for: entry(mode: mode)))), "\(mode)")
        }
        for mode in [HistoryCaptureMode.area, .pdfPage] {
            let page = HistoryItemActions(
                entry: entry(mode: mode), coordinator: coordinator, thumbnail: thumbnail, onRemoveFromCollection: {}
            )
            XCTAssertNil(findAnchor(in: show(page)), "\(mode) in a collection")
        }
    }

    // MARK: - Card toolbar

    func testItemButtonsStayInOneRowThatFitsTheNarrowestCard() throws {  // E3, R3
        let screenshot = entry(mode: .area)
        let recording = entry(mode: .recording)
        func expect(_ name: String, _ view: HistoryItemActions, width: CGFloat, shareAt x: CGFloat?) throws {
            let hostingView = NSHostingView(rootView: view)
            XCTAssertEqual(hostingView.fittingSize, CGSize(width: width, height: 28), name)
            XCTAssertLessThanOrEqual(hostingView.fittingSize.width, 165, name)
            let window = show(view)
            let anchor = findAnchor(in: window)
            XCTAssertEqual(anchor != nil, x != nil, name)
            guard let anchor, let x, let content = window.contentView?.subviews.first else { return }
            let frame = anchor.convert(anchor.bounds, to: content)
            XCTAssertEqual(frame.minX - (content.bounds.width - width) / 2, x, accuracy: 1, name)
            XCTAssertEqual(frame.midY, content.bounds.midY, accuracy: 1, name)
            XCTAssertEqual(frame.width, 24, accuracy: 0.5, name)
            XCTAssertEqual(frame.height, 28, accuracy: 0.5, name)
        }
        // Buttons are 24 pt with 2 pt between them, so the third one is at 52 and the fourth at 78.
        let notLoaded = HistoryItemActions(entry: screenshot, coordinator: coordinator, thumbnail: nil)
        try expect("no thumbnail, no cloud", notLoaded, width: 102, shareAt: 52)
        try expect("no cloud", actions(for: screenshot), width: 128, shareAt: 78)

        coordinator.shareCoordinator = ShareCoordinator(destination: UnusedDestination())
        try expect("cloud", actions(for: screenshot), width: 154, shareAt: 78)
        try expect("uploading", HistoryItemActions(
            entry: screenshot, coordinator: coordinator, thumbnail: thumbnail, isUploading: true
        ), width: 154, shareAt: 78)
        try expect("recording, cloud", actions(for: recording), width: 102, shareAt: nil)
        try expect("collection page", HistoryItemActions(
            entry: screenshot, coordinator: coordinator, thumbnail: thumbnail, onRemoveFromCollection: {}
        ), width: 102, shareAt: nil)
    }

    func testItemButtonsAreBelowTheImage() async throws {  // E1, R1
        let entry = try addScreenshot(width: 20, minute: 0)
        let window = try await showCard(of: entry)

        let content = try XCTUnwrap(window.contentView)
        let share = try anchor(in: window)
        let top = content.bounds.maxY - share.convert(share.bounds, to: content).maxY
        // The image is 16:10 and starts at the top of the card, which grows by 2% around its center.
        let cardTop = (content.bounds.height - Self.cardSize.height * 1.02) / 2
        XCTAssertGreaterThanOrEqual(top, cardTop + Self.cardSize.width / 1.6 * 1.02)
    }

    func testItemCardKeepsItsSizeWhenTheToolbarAppears() throws {  // E2, R2
        coordinator.shareCoordinator = ShareCoordinator(destination: UnusedDestination())
        for mode in [HistoryCaptureMode.area, .recording] {
            for width in [165, 300] as [CGFloat] {
                func size(isHovered: Bool) -> CGSize {
                    NSHostingView(rootView: HistoryItemView(
                        entry: entry(mode: mode), coordinator: coordinator, isHovered: isHovered
                    ).frame(width: width)).fittingSize
                }
                XCTAssertEqual(size(isHovered: true), size(isHovered: false), "\(mode), \(width) pt")
            }
        }
        XCTAssertEqual(
            NSHostingView(rootView: HistoryItemView(entry: entry(mode: .area), coordinator: coordinator)
                .frame(width: Self.cardSize.width)).fittingSize.height,
            Self.cardSize.height, accuracy: 1
        )
    }

    func testFooterShowsEitherTheInfoRowOrTheToolbar() throws {  // E4, R1, R2
        func render(showsToolbar: Bool) throws -> NSBitmapImageRep {
            let footer = HistoryCardFooter(showsToolbar: showsToolbar) {
                Color.red.frame(width: 40, height: 20)
            } toolbar: {
                Color.blue.frame(width: 10, height: 10)
            }
            return NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: footer).cgImage))
        }
        func color(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> NSColor {
            try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        }
        let info = try render(showsToolbar: false)
        XCTAssertEqual([info.pixelsWide, info.pixelsHigh], [40, 20])
        XCTAssertGreaterThan(try color(info, 20, 10).redComponent, 0.8)
        XCTAssertGreaterThan(try color(info, 2, 2).redComponent, 0.8)

        let toolbar = try render(showsToolbar: true)
        XCTAssertEqual([toolbar.pixelsWide, toolbar.pixelsHigh], [40, 20])
        XCTAssertGreaterThan(try color(toolbar, 20, 10).blueComponent, 0.8)
        XCTAssertEqual(try color(toolbar, 2, 2).alphaComponent, 0, "The info row is hidden")
    }

    func testTheCornerOfAnItemButtonWorks() async throws {  // E5, R5
        _ = try addScreenshot(width: 20, minute: 0)
        let window = try await showCard(of: try addScreenshot(width: 21, minute: 1))
        let share = try anchor(in: window)
        let cell = share.convert(share.bounds, to: nil)

        try click(NSPoint(x: cell.minX + 2, y: cell.minY + 2), in: window)

        try await wait { !self.panels.isEmpty }
        XCTAssertEqual(panels.count, 1)
        XCTAssertEqual(try XCTUnwrap(panels.first).files.map(pixelWidth), [21])
    }

    func testClickingTheImageDoesNothingButSelect() async throws {  // E6, R7
        var selections = 0
        var savePanels = 0
        coordinator.savePanelPresentation = SavePanelPresentation(
            schedule: { $0() }, chooseURL: { _ in savePanels += 1; return nil }
        )
        // Selects as the history grid does.
        let window = try await showCard(of: try addScreenshot(width: 20, minute: 0)) { selections += 1 }
        let content = try XCTUnwrap(window.contentView)
        // The image is 16:10 at the top of the card, so this is its center in window coordinates.
        let imageHeight = Self.cardSize.width / 1.6
        let center = NSPoint(
            x: content.bounds.midX, y: content.bounds.midY + (Self.cardSize.height - imageHeight) / 2
        )

        // Where the Share button used to be.
        try click(NSPoint(x: center.x - 17, y: center.y - 17), in: window)
        try await wait { selections == 1 }
        try await wait { !SystemShareSession.shared.isPreparing }
        XCTAssertTrue(panels.isEmpty)
        XCTAssertEqual(savePanels, 0)
    }

    func testCollectionCardKeepsItsSizeWhenTheToolbarAppears() throws {  // E2, R2
        let summary = try addCollection()
        for width in [165, 300] as [CGFloat] {
            func size(isHovered: Bool) -> CGSize {
                NSHostingView(rootView: HistoryCollectionCard(
                    summary: summary, coordinator: coordinator, isHovered: isHovered
                ).frame(width: width)).fittingSize
            }
            XCTAssertEqual(size(isHovered: true), size(isHovered: false), "\(width) pt")
        }
    }

    func testTheCornerOfTheExportButtonExportsTheCollection() async throws {  // E7, R5
        let savePanels = try await savePanelsAfterClickingTheExportCorner(isHovered: true)
        XCTAssertEqual(savePanels, ["Lecture.pdf"])
        XCTAssertNil(coordinator.activeCollectionID)
    }

    func testCollectionCardHasNoButtonsWithoutThePointer() async throws {  // E4, R1
        let savePanels = try await savePanelsAfterClickingTheExportCorner(isHovered: false)
        XCTAssertEqual(savePanels, [])
        XCTAssertNotNil(coordinator.activeCollectionID)
    }

    /// The names offered by the save panels that a click on the corner of the Export button opens.
    private func savePanelsAfterClickingTheExportCorner(isHovered: Bool) async throws -> [String] {
        var savePanels: [String] = []
        coordinator.savePanelPresentation = SavePanelPresentation(
            schedule: { $0() }, chooseURL: { savePanels.append($0.nameFieldStringValue); return nil }
        )
        let window = showCard(of: try addCollection(), isHovered: isHovered)
        let content = try XCTUnwrap(window.contentView)
        // Three buttons in the middle of the 44 pt below the 16:10 image, Export between the others.
        let imageHeight = Self.cardSize.width / 1.6
        let scale = isHovered ? 1.02 : 1
        let export = NSPoint(x: content.bounds.midX, y: content.bounds.midY - imageHeight / 2 * scale)

        try click(NSPoint(x: export.x + 10, y: export.y - 12), in: window)

        try await wait { !savePanels.isEmpty || self.coordinator.activeCollectionID != nil }
        return savePanels
    }

    func testClickingTheCoverOpensTheCollection() async throws {  // E8, R7
        var savePanels = 0
        coordinator.savePanelPresentation = SavePanelPresentation(
            schedule: { $0() }, chooseURL: { _ in savePanels += 1; return nil }
        )
        let summary = try addCollection()
        let window = showCard(of: summary)
        let content = try XCTUnwrap(window.contentView)
        let coverHeight = Self.cardSize.width / 1.6

        try click(NSPoint(
            x: content.bounds.midX, y: content.bounds.midY + (Self.cardSize.height - coverHeight) / 2
        ), in: window)

        try await wait { savePanels > 0 || self.coordinator.activeCollectionID != nil }
        XCTAssertEqual(savePanels, 0)
        XCTAssertEqual(coordinator.activeCollectionID, summary.id)
    }

    // MARK: - Several screenshots

    func testFilterBarSharesOnlyTheScreenshotsOfAMixedSelection() async throws {  // E3, R11
        let screenshots = try (0..<2).map { try addScreenshot(width: 20 + $0, minute: $0) }
        let window = show(HistoryFilterBar(
            coordinator: coordinator, selectedEntries: screenshots + [entry(mode: .recording)]
        ))
        XCTAssertTrue(accessibilityLabels(in: window).contains("Share 2 screenshots"), "\(accessibilityLabels(in: window))")

        try await share(in: window)

        XCTAssertEqual(try XCTUnwrap(panels.first).files.map(pixelWidth), [20, 21])
        let filesOfRecording = try await coordinator.systemShareFiles(for: [entry(mode: .recording), entry(mode: .gif)])
        XCTAssertEqual(filesOfRecording, [])
    }

    func testFilterBarButtonNeedsASelectedScreenshot() throws {  // E4, R11
        func bar(_ entries: [HistoryEntry]) -> NSWindow {
            show(HistoryFilterBar(coordinator: coordinator, selectedEntries: entries))
        }
        XCTAssertNil(findAnchor(in: bar([])))
        XCTAssertNil(findAnchor(in: bar([entry(mode: .recording), entry(mode: .gif)])))
        let one = bar([entry(mode: .window)])
        XCTAssertNotNil(findAnchor(in: one))
        XCTAssertTrue(accessibilityLabels(in: one).contains("Share 1 screenshot"))
        // Left of Export PDF.
        let labels = accessibilityLabels(in: one)
        let share = try XCTUnwrap(labels.firstIndex(of: "Share 1 screenshot"))
        XCTAssertEqual(labels.firstIndex(of: "Export PDF (1)"), share + 1, "\(labels)")
    }

    func testChangingTheSelectionAfterPressingDoesNotChangeTheShare() async throws {  // R12
        let entries = try (0..<3).map { try addScreenshot(width: 20 + $0, minute: $0) }
        let window = makeWindow()
        let hostingView = NSHostingView(
            rootView: HistoryFilterBar(coordinator: coordinator, selectedEntries: Array(entries[0...1]))
        )
        add(hostingView, to: window)

        try anchor(in: window).share()
        hostingView.rootView = HistoryFilterBar(coordinator: coordinator, selectedEntries: [entries[2]])
        hostingView.layoutSubtreeIfNeeded()
        try await wait { !self.panels.isEmpty }
        XCTAssertEqual(try XCTUnwrap(panels.first).files.map(pixelWidth), [20, 21])

        try await share(in: window)
        XCTAssertEqual(try XCTUnwrap(panels.last).files.map(pixelWidth), [22])
    }

    func testSelectingAScreenshotInTheWindowOffersToShareIt() async throws {  // R11, R13
        _ = try addScreenshot(width: 20, minute: 0)
        _ = try addScreenshot(width: 30, minute: 1)
        coordinator.showWindow()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "Screenshot History" && $0.isVisible })
        windows.append(window)
        let content = try XCTUnwrap(window.contentView)
        XCTAssertEqual(content.bounds.width, 800)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(findAnchor(in: window))

        // The first card is the newest screenshot.
        try click(NSPoint(x: 80, y: content.bounds.height - 130), in: window)
        try await wait { self.findAnchor(in: window) != nil }
        try await share(in: window)

        XCTAssertEqual(try XCTUnwrap(panels.first).files.map(pixelWidth), [30])
    }

    func testFilterBarFitsTheDefaultWindowInEveryLanguage() throws {  // E14
        // As many as in the history the window width was chosen for.
        for index in 0..<530 {
            try store.insert(entry(mode: index == 0 ? .recording : .area, minute: index))
        }
        let selected = Array(try store.fetchAll(filter: .screenshots).prefix(12))
        let languages = Bundle.main.localizations.filter { $0 != "Base" }
        XCTAssertEqual(languages.count, 12)
        var widths: [String: CGFloat] = [:]
        for language in languages {
            let bar = HistoryFilterBar(coordinator: coordinator, selectedEntries: selected)
            let view = NSHostingView(rootView: bar.environment(\.locale, Locale(identifier: language)))
            widths[language] = view.fittingSize.width
        }
        let english = try XCTUnwrap(widths["en"])
        XCTAssertGreaterThan(try XCTUnwrap(widths["fr"]), english, "The language must really change")
        for (language, width) in widths {
            XCTAssertLessThanOrEqual(width, 800, language)
        }
    }

    func testButtonLabelsAreTranslatedInEveryLanguage() throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" && $0 != "en" }
        XCTAssertEqual(languages.count, 11)
        for language in languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertNotEqual(bundle.localizedString(forKey: "Share", value: "Share", table: nil), "Share", language)
            let format = bundle.localizedString(forKey: "Share %lld screenshots", value: nil, table: nil)
            for count in [1, 2, 5] {
                let label = String(format: format, locale: Locale(identifier: language), count)
                XCTAssertTrue(label.contains("\(count)"), "\(language): \(label)")
                XCTAssertFalse(label.hasPrefix("Share"), "\(language): \(label)")
            }
        }
    }

    // MARK: - History

    private struct UnusedDestination: ShareDestination {
        func upload(file: URL, key: String, contentType: String) async throws -> URL { throw ShareError.notConfigured }
        func publicURL(for key: String) -> URL { URL(fileURLWithPath: "/\(key)") }
        func delete(key: String) async throws {}
        func validateConfig() async throws {}
    }

    private let thumbnail = NSImage(size: NSSize(width: 16, height: 10))

    private func entry(mode: HistoryCaptureMode, minute: Int = 0) -> HistoryEntry {
        HistoryEntry(
            createdAt: start.addingTimeInterval(Double(minute) * 60), captureMode: mode, imageWidth: 8, imageHeight: 6,
            thumbnailFileName: "thumbnail.jpg", fullImageFileName: "capture.png", fileSize: 1
        )
    }

    private func originalURL(of entry: HistoryEntry) -> URL {
        store.entriesDirectory.appendingPathComponent(entry.id.uuidString).appendingPathComponent("capture.png")
    }

    /// Adds a blue screenshot, stored as a capture is; its width tells it apart.
    private func addScreenshot(
        width: Int, height: Int = 12, minute: Int, app: String = "Notes", pixelScale: CGFloat = 1, noise: Bool = false
    ) throws -> HistoryEntry {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        if noise {
            arc4random_buf(&pixels, pixels.count)
        } else {
            for index in stride(from: 0, to: pixels.count, by: 4) { (pixels[index], pixels[index + 1]) = (0, 0) }
        }
        let image = try pixels.withUnsafeMutableBytes { buffer in
            try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.makeImage())
        }
        let data = try XCTUnwrap(ImageUtilities.pngData(from: image, pixelScale: pixelScale))
        let entry = HistoryEntry(
            createdAt: start.addingTimeInterval(Double(minute) * 60), captureMode: .area,
            imageWidth: width, imageHeight: height, sourceAppName: app,
            thumbnailFileName: "thumbnail.jpg", fullImageFileName: "capture.png", fileSize: Int64(data.count)
        )
        let folder = originalURL(of: entry).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: originalURL(of: entry))
        try data.write(to: folder.appendingPathComponent("thumbnail.jpg"))
        try store.insert(entry)
        return entry
    }

    /// Adds a PDF collection with one page whose image exists, which exporting needs.
    private func addCollection() throws -> HistoryCollectionSummary {
        let collection = HistoryCollection(title: "Lecture")
        try store.createCollection(collection)
        coordinator.addEntries([try addScreenshot(width: 20, minute: 0)], toCollection: collection.id)
        return try XCTUnwrap(coordinator.collections.first)
    }

    /// Files written for dragging or sharing by these tests.
    private func writtenFiles() -> [URL] {
        let dragFolder = QuickAccessDragFileStore().directory
        let shareFolder = dragFolder.deletingLastPathComponent().appendingPathComponent("SystemShareFiles")
        let files = [dragFolder, shareFolder].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
        }
        return files.filter { $0.lastPathComponent.hasPrefix(filePrefix) }
    }

    private func decode(_ file: URL) throws -> NSBitmapImageRep {
        try XCTUnwrap(NSBitmapImageRep(data: try Data(contentsOf: file)))
    }

    private func pixelWidth(_ file: URL) throws -> Int { try decode(file).pixelsWide }

    private func centerRed(of file: URL) throws -> CGFloat {
        let image = try decode(file)
        let color = image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)
        return try XCTUnwrap(color?.usingColorSpace(.deviceRGB)).redComponent
    }

    // MARK: - Windows

    private func actions(for entry: HistoryEntry) -> HistoryItemActions {
        HistoryItemActions(entry: entry, coordinator: coordinator, thumbnail: thumbnail)
    }

    /// Presses the button and waits until the panel opens or the failure is reported.
    private func share(from view: some View) async throws {
        try await share(in: show(view))
    }

    private func share(in window: NSWindow) async throws {
        let outcomes = panels.count + failedCounts.count
        try anchor(in: window).share()
        try await wait { self.panels.count + self.failedCounts.count > outcomes }
    }

    /// The narrowest card in the history grid, before it grows under the pointer.
    private static let cardSize = CGSize(width: 165, height: 147)

    // Cards fill the height they are offered, and the history grid offers none.

    /// A card under the pointer, once its thumbnail has loaded. Dragging needs the thumbnail.
    private func showCard(of entry: HistoryEntry, onTap: @escaping () -> Void = {}) async throws -> NSWindow {
        let window = show(
            HistoryItemView(entry: entry, coordinator: coordinator, isHovered: true)
                .frame(width: Self.cardSize.width)
                .fixedSize(horizontal: false, vertical: true)
                .simultaneousGesture(TapGesture().onEnded(onTap)),
            height: 240
        )
        try await wait { self.accessibilityLabels(in: window).contains("Drag Screenshot") }
        return window
    }

    private func showCard(of summary: HistoryCollectionSummary, isHovered: Bool = true) -> NSWindow {
        show(
            HistoryCollectionCard(summary: summary, coordinator: coordinator, isHovered: isHovered)
                .frame(width: Self.cardSize.width)
                .fixedSize(horizontal: false, vertical: true),
            height: 240
        )
    }

    private func makeWindow(height: CGFloat = 100) -> NSWindow {
        let area = NSScreen.main?.visibleFrame ?? .zero
        let window = NSWindow(
            contentRect: NSRect(x: area.minX + 40, y: area.minY + 40, width: 800, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSView()
        windows.append(window)
        window.orderFrontRegardless()
        return window
    }

    private func add(_ view: NSView, to window: NSWindow) {
        guard let content = window.contentView else { return }
        view.frame = content.bounds
        content.addSubview(view)
        view.layoutSubtreeIfNeeded()
    }

    private func show(_ view: some View, height: CGFloat = 100) -> NSWindow {
        let window = makeWindow(height: height)
        add(NSHostingView(rootView: view), to: window)
        return window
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

    /// What VoiceOver reads, in order.
    private func accessibilityLabels(in window: NSWindow) -> [String] {
        accessibilityElements(in: window).map(\.label)
    }

    private func accessibilityElements(in window: NSWindow) -> [(label: String, element: AnyObject)] {
        // SwiftUI builds its accessibility tree only while an assistive app seems to be running.
        func setAssistive(_ isOn: Bool) {
            let setter = NSSelectorFromString("accessibilitySetValue:forAttribute:")
            NSApp.perform(setter, with: isOn, with: "AXEnhancedUserInterface")
        }
        func labeled(_ element: AnyObject) -> [(label: String, element: AnyObject)] {
            let label = (element.accessibilityLabel?() ?? nil) ?? ""
            let children = (element.accessibilityChildren?() ?? nil) ?? []
            return (label.isEmpty ? [] : [(label, element)]) + children.flatMap { labeled($0 as AnyObject) }
        }
        setAssistive(true)
        defer { setAssistive(false) }
        guard let content = window.contentView else { return [] }
        return labeled(content)
    }

    /// Clicks even while another app is in front, where the history grid would ignore the first click.
    private func click(_ point: NSPoint, in window: NSWindow) throws {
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

    private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}
