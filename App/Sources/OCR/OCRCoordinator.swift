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
    private var overlayWindows: [CaptureOverlayWindow] = []
    private var onboardingWindow: OCROnboardingWindow?
    private var ocrOverlayWindow: OCROverlayWindow?
    private var toastWindow: ToastWindow?
    @ObservationIgnored private lazy var runner = OCRRequestRunner(
        showProgress: { [weak self] screen in self?.showProgressToast(screen: screen) },
        hideProgress: { [weak self] in self?.hideProgressToast() }
    )

    init(settings: AppSettings) {
        self.settings = settings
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

        runner.run(on: screen, capture: Self.areaCapture(rect: rect, screen: screen), recognize: { image in
            try await OCRContent.recognize(image: image, detectURLs: false, primaryLanguage: primaryLanguage)
        }, completion: { [self] result in
            switch result {
            case .success(let regions):
                let separator = settings.ocrKeepLineBreaks ? "\n" : " "
                let text = OCRContent.joinedText(regions, separator: separator)

                if text.isEmpty {
                    showToast("No text detected", icon: "info.circle.fill", iconColor: .systemYellow, screen: screen)
                } else {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                    let message = regions.allSatisfy(\.isQRCode)
                        ? String(localized: "Copied QR code")
                        : "Copied \(text.count) characters"
                    showToast(message, screen: screen)
                }
            case .failure(let error):
                logger.error("Instant OCR failed: \(error.localizedDescription, privacy: .public)")
                showToast("OCR: \(error.localizedDescription)", icon: "xmark.circle.fill", iconColor: .systemRed, screen: screen)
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

        runner.run(on: screen, capture: Self.areaCapture(rect: rect, screen: screen), recognize: { image -> String? in
            let tables = try await TableRecognizer.recognize(
                image: image,
                languages: OCRContent.recognitionLanguages(primary: primaryLanguage)
            )
            return MarkdownTable.format(tables, primaryLanguage: primaryLanguage)
        }, completion: { [self] result in
            switch result {
            case .success(let markdown):
                switch Self.deliverTable(markdown, to: .general) {
                case .copied:
                    showToast(String(localized: "Copied table"), screen: screen)
                case .noTable:
                    showToast(String(localized: "No table detected"), icon: "info.circle.fill", iconColor: .systemYellow, screen: screen)
                }
            case .failure(let error):
                logger.error("Table OCR failed: \(error.localizedDescription, privacy: .public)")
                showToast("OCR: \(error.localizedDescription)", icon: "xmark.circle.fill", iconColor: .systemRed, screen: screen)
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
        runner.run(on: anchorScreen, capture: { image }, recognize: { image in
            try await OCRContent.recognize(image: image, detectURLs: detectLinks, primaryLanguage: primaryLanguage)
        }, completion: { [self] result in
            switch result {
            case .success(let regions):
                if regions.isEmpty {
                    showToast("No text detected", icon: "info.circle.fill", iconColor: .systemYellow)
                    return
                }

                showOCROverlay(image: image, regions: regions, anchorScreen: anchorScreen)
            case .failure(let error):
                logger.error("Visual OCR failed: \(error.localizedDescription, privacy: .public)")
                showToast("OCR: \(error.localizedDescription)", icon: "xmark.circle.fill", iconColor: .systemRed)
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

    private func showProgressToast(screen: NSScreen?) {
        toastWindow?.orderOut(nil)
        toastWindow = ToastWindow.showProgress(message: String(localized: "Recognizing text…"), screen: screen)
    }

    private func hideProgressToast() {
        toastWindow?.orderOut(nil)
        toastWindow = nil
    }
}
