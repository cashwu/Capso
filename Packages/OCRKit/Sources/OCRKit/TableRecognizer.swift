// Packages/OCRKit/Sources/OCRKit/TableRecognizer.swift
import CoreGraphics
import Foundation
import Vision

/// Finds tables in an image with Vision's document recognition.
@available(macOS 26, *)
public enum TableRecognizer {
    /// Tables in the order Vision returns them.
    /// - Parameter languages: As for `TextRecognizer.recognize`; `nil` lets Vision detect the language.
    public static func recognize(image: CGImage, languages: [String]?) async throws -> [RecognizedTable] {
        let observations = try await request(languages: languages).perform(on: image)
        return observations.flatMap(\.document.tables).map { table in
            RecognizedTable(cells: table.rows.joined().map { cell in
                RecognizedTable.Cell(
                    rows: cell.rowRange,
                    columns: cell.columnRange,
                    text: cell.content.text.transcript
                )
            })
        }
    }

    static func request(languages: [String]?) -> RecognizeDocumentsRequest {
        var request = RecognizeDocumentsRequest()
        if let languages {
            request.textRecognitionOptions.recognitionLanguages = languages.map(Locale.Language.init(identifier:))
            request.textRecognitionOptions.automaticallyDetectLanguage = false
        } else {
            request.textRecognitionOptions.automaticallyDetectLanguage = true
        }
        return request
    }
}
