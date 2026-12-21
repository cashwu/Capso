import Foundation
import Testing
@testable import OCRKit

// R16 of docs/superpowers/specs/2026-12-21-ocr-paddle-engine-design.md.

private let success = #"{"status":"success"}"#

private func progress(_ digest: String, _ completed: Int?) -> String {
    let completed = completed.map { #","completed":\#($0)"# } ?? ""
    return #"{"status":"pulling \#(digest)","digest":"sha256:\#(digest)","total":500\#(completed)}"#
}

private func unusedLauncher() -> FakeLauncher {
    FakeLauncher { Issue.record("downloading must not launch Ollama") }
}

/// Downloads to the end; returns every progress value and the final error.
private func run(
    _ server: FakeOllama, idle: Duration = .seconds(20)
) async -> (fractions: [Double], error: (any Error)?) {
    var fractions: [Double] = []
    do {
        let ocr = ollama(server, launcher: unusedLauncher(), downloadIdle: idle, modelSize: 1_000)
        for try await fraction in ocr.downloadModel() { fractions.append(fraction) }
        return (fractions, nil)
    } catch {
        return (fractions, error)
    }
}

private func reason(_ error: (any Error)?) -> String? {
    if case .failed(let reason) = error as? OllamaOCRError { reason } else { nil }
}

struct OllamaDownloadTests {
    @Test func requestsTheModel() async throws {
        let server = try await FakeOllama { _ in .lines(success) }
        for try await _ in ollama(server, launcher: unusedLauncher()).downloadModel() {}
        let request = try #require(server.requests.first)
        #expect(server.requests.count == 1)
        #expect(request.method == "POST")
        #expect(request.path == "/api/pull")
        let body = try JSONSerialization.jsonObject(with: request.body) as? NSDictionary
        #expect(body == ["model": paddleModel, "stream": true] as NSDictionary)
    }

    /// Ollama reports each file separately; progress is their sum and never goes back.
    @Test func progressSumsEveryFileAndNeverGoesBack() async throws {
        let server = try await FakeOllama { _ in
            .lines(
                #"{"status":"pulling manifest"}"#, progress("a", nil), progress("a", 250),
                progress("a", 500), progress("b", nil), progress("b", 100), progress("b", 50),
                progress("b", 400), success)
        }
        let result = await run(server)
        #expect(result.fractions == [0.25, 0.5, 0.6, 0.9, 1])
        #expect(result.error == nil)
    }

    /// Verifying and writing still follow, so 100% waits for `success`.
    @Test func atMost99PercentBeforeSuccess() async throws {
        let server = try await FakeOllama { _ in
            .lines(
                progress("a", 500), progress("b", 500), #"{"status":"verifying sha256 digest"}"#,
                success)
        }
        #expect(await run(server).fractions == [0.5, 0.99, 1])
    }

    @Test func errorInTheStreamFails() async throws {
        let server = try await FakeOllama { _ in
            .lines(progress("a", 250), #"{"error":"max retries exceeded"}"#)
        }
        let result = await run(server)
        #expect(result.fractions == [0.25])
        #expect(reason(result.error)?.contains("max retries exceeded") == true)
    }

    @Test(arguments: [FakeOllama.Ending.finished, .dropped])
    func endingWithoutSuccessFails(ending: FakeOllama.Ending) async throws {
        let server = try await FakeOllama { _ in
            .lines(progress("a", 500), progress("b", 500), ending: ending)
        }
        let result = await run(server)
        #expect(!result.fractions.contains(1))
        #expect(reason(result.error) != nil, "\(String(describing: result.error))")
    }

    @Test func httpErrorCarriesTheReason() async throws {
        let server = try await FakeOllama { _ in
            .init(status: 400, chunks: [Data(#"{"error":"invalid model name"}"#.utf8)])
        }
        #expect(reason(await run(server).error)?.contains("invalid model name") == true)
    }

    @Test func notRunningMeansNotResponding() async throws {
        // A reserved port with no service.
        let ocr = OllamaOCR(
            launcher: unusedLauncher(), baseURL: URL(string: "http://127.0.0.1:1")!,
            modelName: paddleModel, limits: .init())
        await #expect(throws: OllamaOCRError.notResponding) {
            for try await _ in ocr.downloadModel() {}
        }
    }

    /// A download may take long; give up only when reports stop for the idle limit.
    @Test func onlyAStallTimesOutAndTheTotalTimeIsUnlimited() async throws {
        let steps = (1...10).map { Data((progress("a", $0 * 10) + "\n").utf8) }
        let stalled = try await FakeOllama { _ in .init(chunks: [steps[0]], ending: .hanging) }
        let start = ContinuousClock.now
        #expect(reason(await run(stalled, idle: .milliseconds(300)).error) != nil)
        #expect(ContinuousClock.now - start < .seconds(5))

        let slow = try await FakeOllama(chunkInterval: .milliseconds(100)) { _ in
            .init(chunks: steps + [Data(success.utf8)])
        }
        #expect(await run(slow, idle: .milliseconds(600)).fractions.last == 1)
    }

    /// Ollama stops downloading only once the connection closes; asking again resumes.
    @Test func cancellingClosesTheConnection() async throws {
        let server = try await FakeOllama { _ in .lines(progress("a", 250), ending: .hanging) }
        let ocr = ollama(server, launcher: unusedLauncher())
        let task = Task {
            for try await _ in ocr.downloadModel() { return }
        }
        try await task.value
        try await eventually { server.closedByClient == 1 }

        let waiting = Task {
            for try await _ in ocr.downloadModel() {}
        }
        try await eventually { server.requests.count == 2 }
        waiting.cancel()
        try await eventually { server.closedByClient == 2 }
    }

    @Test func doesNotFollowRedirects() async throws {
        let other = try await FakeOllama { _ in .lines(success) }
        let target = other.baseURL.absoluteString + "/api/pull"
        let server = try await FakeOllama { _ in .init(status: 307, headers: ["Location": target]) }
        #expect(await run(server).error != nil)
        #expect(other.requests.isEmpty)
    }
}
