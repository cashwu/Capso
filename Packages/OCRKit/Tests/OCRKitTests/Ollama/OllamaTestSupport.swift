import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import OCRKit

let paddleModel = "hf.co/PaddlePaddle/PaddleOCR-VL-1.5-GGUF:latest"

/// A 2×2 white image; the fake server never looks at it.
let testImage: CGImage = {
    let context = CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
    return context.makeImage()!
}()

/// Records calls, and can simulate Ollama missing or never becoming ready.
final class FakeLauncher: OllamaLaunching {
    private let calls = Mutex(0)
    private let onLaunch: @Sendable () async throws -> Void

    var count: Int { calls.withLock { $0 } }

    init(onLaunch: @escaping @Sendable () async throws -> Void = {}) { self.onLaunch = onLaunch }

    func launch() async throws {
        calls.withLock { $0 += 1 }
        try await onLaunch()
    }
}

final class Phases: Sendable {
    private let phases = Mutex<[OllamaPhase]>([])
    var all: [OllamaPhase] { phases.withLock { $0 } }
    func add(_ phase: OllamaPhase) { phases.withLock { $0.append(phase) } }
}

/// The model is installed; recognition answers with `chat`.
func readyServer(chat: FakeOllama.Response) async throws -> FakeOllama {
    try await FakeOllama { $0.path == "/api/tags" ? .models(paddleModel) : chat }
}

/// Limits not under test are long, so a test slowed by the wrong limit stands out.
func ollama(
    _ server: FakeOllama, launcher: FakeLauncher = FakeLauncher(),
    state: Duration = .seconds(20), launch: Duration = .seconds(20),
    recognition: Duration = .seconds(20), downloadIdle: Duration = .seconds(20),
    modelSize: Int64 = OllamaOCR.modelSize
) -> OllamaOCR {
    OllamaOCR(
        launcher: launcher, baseURL: server.baseURL, modelName: paddleModel,
        limits: .init(
            state: state, launch: launch, recognition: recognition,
            launchPollInterval: .milliseconds(10), downloadIdle: downloadIdle),
        modelSize: modelSize)
}

extension OllamaOCR {
    func lines(phases: Phases = Phases()) async throws -> OllamaResult<[String]> {
        try await recognizeLines(in: testImage, onPhase: { phases.add($0) })
    }

    func tables(phases: Phases = Phases()) async throws -> OllamaResult<[RecognizedTable]> {
        try await recognizeTables(in: testImage, onPhase: { phases.add($0) })
    }
}

/// Waits for another thread's record; fails the test after 5 seconds.
func eventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        try #require(ContinuousClock.now < deadline, "the expected state never came")
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Rows of cell texts, so table expectations read like the table.
func grid(_ table: RecognizedTable) -> [[String]] {
    let rows = (table.cells.map(\.rows.upperBound).max() ?? -1) + 1
    let columns = (table.cells.map(\.columns.upperBound).max() ?? -1) + 1
    var grid = Array(repeating: Array(repeating: "", count: columns), count: rows)
    for cell in table.cells where grid[cell.rows.lowerBound][cell.columns.lowerBound].isEmpty {
        grid[cell.rows.lowerBound][cell.columns.lowerBound] = cell.text
    }
    return grid
}

func expectFailure(
    _ body: () async throws -> Void, sourceLocation: SourceLocation = #_sourceLocation,
    where matches: (String) -> Bool
) async {
    do {
        try await body()
        Issue.record("expected a failure", sourceLocation: sourceLocation)
    } catch OllamaOCRError.failed(let reason) {
        #expect(matches(reason), "\(reason)", sourceLocation: sourceLocation)
    } catch {
        Issue.record("expected .failed, got \(error)", sourceLocation: sourceLocation)
    }
}
