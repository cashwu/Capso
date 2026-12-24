import Foundation
import Testing
@testable import SharedKit

@Suite("OCR engine setting")
struct OCREngineSettingTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = temporaryDefaultsSuite("test.ocrEngine")
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }

    @Test("Defaults to PaddleOCR-VL, including for users upgrading without a stored value (R1)")
    func defaultsToPaddleOCRVL() {
        withDefaults { defaults in
            #expect(AppSettings(defaults: defaults).ocrEngine == .paddleOCRVL)
        }
    }

    @Test("Persists the chosen engine (R1)")
    func persists() {
        withDefaults { defaults in
            AppSettings(defaults: defaults).ocrEngine = .vision
            #expect(AppSettings(defaults: defaults).ocrEngine == .vision)
            #expect(defaults.string(forKey: "ocrEngine") == "vision")

            AppSettings(defaults: defaults).ocrEngine = .paddleOCRVL
            #expect(AppSettings(defaults: defaults).ocrEngine == .paddleOCRVL)
        }
    }

    @Test("Treats an unknown stored value as PaddleOCR-VL (R1)", arguments: ["tesseract", "", "Vision"])
    func unknownValueMeansPaddleOCRVL(stored: String) {
        withDefaults { defaults in
            defaults.set(stored, forKey: "ocrEngine")
            #expect(AppSettings(defaults: defaults).ocrEngine == .paddleOCRVL)
        }
    }

    @Test("Treats a stored value of the wrong type as PaddleOCR-VL (R1)")
    func wronglyTypedValueMeansPaddleOCRVL() {
        withDefaults { defaults in
            defaults.set(1, forKey: "ocrEngine")
            #expect(AppSettings(defaults: defaults).ocrEngine == .paddleOCRVL)
        }
    }
}
