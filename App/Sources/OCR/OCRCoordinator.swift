// App/Sources/OCR/OCRCoordinator.swift
import AppKit
import Observation
import os.log
import CaptureKit
import OCRKit
import SharedKit

private let logger = Logger(subsystem: "com.awesomemacapps.capso", category: "OCR")

@MainActor
@Observable
final class OCRCoordinator {
    private let settings: AppSettings
    private let ollama: any OllamaRecognizing
    private let ocrPrewarmer: OCRPrewarmer
    private var overlayWindows: [CaptureOverlayWindow] = []
    private var onboardingWindow: OCROnboardingWindow?
    private var ocrOverlayWindow: OCROverlayWindow?
    private var toastWindow: ToastWindow?
    @ObservationIgnored private lazy var runner = OCRRequestRunner(
        showProgress: { [weak self] screen, phase in self?.showProgressToast(screen: screen, phase: phase) },
        hideProgress: { [weak self] in self?.hideProgressToast() }
    )

    init(settings: AppSettings, ollama: any OllamaRecognizing, ocrPrewarmer: OCRPrewarmer) {
        self.settings = settings
        self.ollama = ollama
        self.ocrPrewarmer = ocrPrewarmer
    }

    // MARK: - Engine and notices

    /// A toast for a finished capture.
    struct OCRNotice: Equatable {
        enum Style: Equatable { case success, warning, failure }
        let message: String
        let style: Style
        /// Whether the text recognition settings should open.
        let opensSettings: Bool
    }

    /// The engine for Capture Text and Capture Table; Visual OCR always uses Vision.
    static func engine(for engine: OCREngine, ollama: any OllamaRecognizing) -> OCRContent.Engine {
        switch engine {
        case .paddleOCRVL: .paddleOCRVL(ollama)
        case .vision: .vision
        }
    }

    static func notice(for error: any Error) -> OCRNotice {
        func failure(_ message: String, opensSettings: Bool = false) -> OCRNotice {
            OCRNotice(message: message, style: .failure, opensSettings: opensSettings)
        }
        switch error as? OllamaOCRError {
        case .notInstalled: return failure(String(localized: "Ollama isn't installed"), opensSettings: true)
        case .modelMissing:
            return failure(String(localized: "The PaddleOCR-VL model isn't downloaded"), opensSettings: true)
        case .notResponding: return failure(String(localized: "Ollama isn't responding"))
        case .timedOut: return failure(String(localized: "Recognition timed out"))
        case .repetitive: return failure(String(localized: "The output kept repeating. Try a smaller area."))
        case .failed(let reason): return failure("OCR: \(reason)")
        case nil: return failure("OCR: \(error.localizedDescription)")
        }
    }

    /// Settings would cover the area selection of the next capture, so they stay closed while it is open.
    static func opensSettings(_ notice: OCRNotice, overlayOpen: Bool) -> Bool {
        notice.opensSettings && !overlayOpen
    }

    private var engine: OCRContent.Engine { Self.engine(for: settings.ocrEngine, ollama: ollama) }

    /// The toast after copying; an unfinished result gets a warning instead.
    static func copiedNotice(_ message: String, isComplete: Bool) -> OCRNotice {
        isComplete
            ? OCRNotice(message: message, style: .success, opensSettings: false)
            : OCRNotice(
                message: String(localized: "Copied, but the result may be incomplete"),
                style: .warning, opensSettings: false
            )
    }

    private func show(_ notice: OCRNotice, screen: NSScreen?) {
        switch notice.style {
        case .success: showToast(notice.message, screen: screen)
        case .warning:
            showToast(notice.message, icon: "exclamationmark.triangle.fill", iconColor: .systemYellow, screen: screen)
        case .failure: showToast(notice.message, icon: "xmark.circle.fill", iconColor: .systemRed, screen: screen)
        }
    }

    private func showFailure(_ error: any Error, screen: NSScreen?) {
        let notice = Self.notice(for: error)
        show(notice, screen: screen)
        if Self.opensSettings(notice, overlayOpen: !overlayWindows.isEmpty) {
            NotificationCenter.default.post(name: .openPreferencesTab, object: PreferencesTab.ocr)
        }
    }

    // MARK: - Instant OCR

    func startInstantOCR() {
        startAreaOCR { [weak self] rect, screen in
            self?.performInstantOCR(rect: rect, screen: screen)
        }
    }

    /// Instant OCR and Capture Table share the onboarding and the area selection.
    private func startAreaOCR(perform: @escaping (CGRect, NSScreen) -> Void) {
        if !settings.ocrOnboardingShown {
            showOnboarding { [weak self] in
                self?.beginAreaOCRFlow(perform: perform)
            }
        } else {
            beginAreaOCRFlow(perform: perform)
        }
    }

    private func beginAreaOCRFlow(perform: @escaping (CGRect, NSScreen) -> Void) {
        // Defer one run loop turn so the triggering event (menu click / global
        // hotkey) fully settles before the overlay becomes key — without the
        // previous fixed 150 ms wait on every invocation.
        DispatchQueue.main.async { [weak self] in
            self?.showOverlayForOCR(perform: perform)
        }
    }

    private func showOverlayForOCR(perform: @escaping (CGRect, NSScreen) -> Void) {
        ocrPrewarmer.prewarmForInteraction()
        dismissOverlay()
        for screen in NSScreen.screens {
            let overlay = CaptureOverlayWindow(
                screen: screen,
                settings: settings,
                handlesGlobalKeyEvents: overlayWindows.isEmpty,
                presetsDisabled: true
            )
            overlay.onAreaSelected = { [weak self] rect, screen in
                self?.dismissOverlay()
                perform(rect, screen)
            }
            overlay.onCancelled = { [weak self] in
                self?.dismissOverlay()
            }
            overlay.activate(mode: .area)
            overlayWindows.append(overlay)
        }
    }

    private func performInstantOCR(rect: CGRect, screen: NSScreen) {
        let primaryLanguage = settings.ocrPrimaryLanguage
        let engine = self.engine

        runner.run(on: screen, capture: Self.areaCapture(rect: rect, screen: screen), recognize: { image, phase in
            try await OCRContent.recognize(
                image: image, engine: engine, detectURLs: false, primaryLanguage: primaryLanguage, onPhase: phase
            )
        }, completion: { [self] result in
            switch result {
            case .success(let outcome):
                let regions = outcome.value
                let separator = settings.ocrKeepLineBreaks ? "\n" : " "
                let text = OCRContent.joinedText(regions, separator: separator)

                if text.isEmpty {
                    showToast(String(localized: "No text detected"), icon: "info.circle.fill", iconColor: .systemYellow, screen: screen)
                } else {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                    let message = regions.allSatisfy(\.isQRCode)
                        ? String(localized: "Copied QR code")
                        : Self.copiedCharacters(text.count)
                    show(Self.copiedNotice(message, isComplete: outcome.isComplete), screen: screen)
                }
            case .failure(let error):
                logger.error("Instant OCR failed: \(String(describing: error), privacy: .public)")
                showFailure(error, screen: screen)
            }
        })
    }

    private static func areaCapture(rect: CGRect, screen: NSScreen) -> @MainActor () async throws -> CGImage {
        let screenFrame = screen.frame
        // rect is already in view-local coords (0..screenWidth, 0..screenHeight, bottom-left origin)
        // Only flip Y for ScreenCaptureKit (top-left origin)
        let screenRect = CGRect(
            x: rect.origin.x,
            y: screenFrame.height - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
        let displayID = screen.displayID
        return {
            try await ScreenCaptureManager.captureArea(rect: screenRect, displayID: displayID).image
        }
    }

    // MARK: - Capture Table

    enum TableDelivery: Equatable { case copied, noTable }

    @available(macOS 26, *)
    func startTableOCR() {
        startAreaOCR { [weak self] rect, screen in
            self?.performTableOCR(rect: rect, screen: screen)
        }
    }

    @available(macOS 26, *)
    private func performTableOCR(rect: CGRect, screen: NSScreen) {
        let primaryLanguage = settings.ocrPrimaryLanguage
        let engine = self.engine

        runner.run(on: screen, capture: Self.areaCapture(rect: rect, screen: screen), recognize: { image, phase in
            try await OCRContent.recognizeTable(
                image: image, engine: engine, primaryLanguage: primaryLanguage, onPhase: phase
            )
        }, completion: { [self] result in
            switch result {
            case .success(let outcome):
                switch Self.deliverTable(outcome.value, to: .general) {
                case .copied:
                    show(Self.copiedNotice(String(localized: "Copied table"), isComplete: outcome.isComplete), screen: screen)
                case .noTable:
                    showToast(String(localized: "No table detected"), icon: "info.circle.fill", iconColor: .systemYellow, screen: screen)
                }
            case .failure(let error):
                logger.error("Table OCR failed: \(String(describing: error), privacy: .public)")
                showFailure(error, screen: screen)
            }
        })
    }

    /// Replaces the clipboard with the Markdown; leaves it alone when there is no table.
    static func deliverTable(_ markdown: String?, to pasteboard: NSPasteboard) -> TableDelivery {
        guard let markdown else { return .noTable }
        pasteboard.clearContents()
        pasteboard.setString(markdown, forType: .string)
        return .copied
    }

    static func copiedCharacters(_ count: Int, bundle: Bundle = .main, locale: Locale = .current) -> String {
        String(localized: "Copied \(count) characters", bundle: bundle, locale: locale)
    }

    // MARK: - Visual OCR

    /// - Parameter anchorScreen: The screen where the capture came from /
    ///   where the user was focused. When nil, the overlay falls back to the
    ///   primary display — use the nil form only when we genuinely don't know
    ///   (e.g. menu-bar invocation with no prior anchor).
    func startVisualOCR(image: CGImage, anchorScreen: NSScreen? = nil) {
        if !settings.ocrOnboardingShown {
            showOnboarding { [weak self] in
                self?.beginVisualOCR(image: image, anchorScreen: anchorScreen)
            }
        } else {
            beginVisualOCR(image: image, anchorScreen: anchorScreen)
        }
    }

    private func beginVisualOCR(image: CGImage, anchorScreen: NSScreen?) {
        let detectLinks = settings.ocrDetectLinks
        let primaryLanguage = settings.ocrPrimaryLanguage
        runner.run(on: anchorScreen, capture: { image }, recognize: { image, phase in
            try await OCRContent.recognize(
                image: image, engine: .vision, detectURLs: detectLinks, primaryLanguage: primaryLanguage, onPhase: phase
            ).value
        }, completion: { [self] result in
            switch result {
            case .success(let regions):
                if regions.isEmpty {
                    showToast(String(localized: "No text detected"), icon: "info.circle.fill", iconColor: .systemYellow)
                    return
                }

                showOCROverlay(image: image, regions: regions, anchorScreen: anchorScreen)
            case .failure(let error):
                logger.error("Visual OCR failed: \(error.localizedDescription, privacy: .public)")
                showToast(String(localized: "OCR: \(error.localizedDescription)"), icon: "xmark.circle.fill", iconColor: .systemRed)
            }
        })
    }

    private func showOCROverlay(image: CGImage, regions: [TextRegion], anchorScreen: NSScreen?) {
        ocrOverlayWindow?.close()
        ocrOverlayWindow = OCROverlayWindow(image: image, regions: regions, anchorScreen: anchorScreen)
        ocrOverlayWindow?.onClose = { [weak self] in
            self?.ocrOverlayWindow = nil
        }
        ocrOverlayWindow?.show()
    }

    // MARK: - Onboarding

    private func showOnboarding(then action: @escaping () -> Void) {
        ocrPrewarmer.prewarmForInteraction()
        // Tear down any existing panel first (same pattern as showOCROverlay):
        // re-triggering OCR while onboarding is still open would otherwise
        // orphan the old panel with its repeatForever animations running.
        onboardingWindow?.close()
        onboardingWindow = OCROnboardingWindow(onDismiss: { [weak self] in
            self?.settings.ocrOnboardingShown = true
            self?.onboardingWindow?.close()
            action()
        })
        onboardingWindow?.onClose = { [weak self] in
            self?.onboardingWindow = nil
        }
        onboardingWindow?.show()
    }

    // MARK: - Helpers

    private func dismissOverlay() {
        for window in overlayWindows {
            window.deactivate()
        }
        overlayWindows.removeAll()
    }

    private func showToast(_ message: String, icon: String = "checkmark.circle.fill", iconColor: NSColor = .systemGreen, screen: NSScreen? = nil) {
        toastWindow?.orderOut(nil)
        toastWindow = ToastWindow(message: message, icon: icon, iconColor: iconColor, screen: screen)
        toastWindow?.show()
    }

    private func showProgressToast(screen: NSScreen?, phase: OllamaPhase) {
        toastWindow?.orderOut(nil)
        let message = switch phase {
        case .launchingOllama: String(localized: "Starting Ollama…")
        case .recognizing: String(localized: "Recognizing text…")
        }
        toastWindow = ToastWindow.showProgress(message: message, screen: screen)
    }

    private func hideProgressToast() {
        toastWindow?.orderOut(nil)
        toastWindow = nil
    }
}
