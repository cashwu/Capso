import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
@testable import OCRKit

// Examples (E) and rules (R) refer to
// docs/superpowers/specs/2026-12-21-ocr-paddle-engine-design.md.

struct OllamaRequestTests {
    /// R18: the address, model and options are fixed.
    @Test(arguments: [("lines", "Spotting:"), ("tables", "Table Recognition:")])
    func sendsTheModelPromptAndOptions(mode: String, prompt: String) async throws {
        let server = try await readyServer(chat: .chat(["x"]))
        let ocr = ollama(server)
        if mode == "lines" { _ = try await ocr.lines() } else { _ = try await ocr.tables() }

        let request = try #require(server.requests.last)
        #expect(request.method == "POST")
        #expect(request.path == "/api/chat")
        let body = try #require(try JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        #expect(body["model"] as? String == paddleModel)
        #expect(body["stream"] as? Bool == true)
        #expect(body["keep_alive"] as? String == "30m")
        #expect(
            body["options"] as? NSDictionary
                == ["num_ctx": 16384, "num_predict": 8000, "temperature": 0] as NSDictionary)
        let messages = try #require(body["messages"] as? [[String: Any]])
        try #require(messages.count == 1)
        #expect(messages[0]["role"] as? String == "user")
        #expect(messages[0]["content"] as? String == prompt)
        let images = try #require(messages[0]["images"] as? [String])
        try #require(images.count == 1)
        let png = try #require(Data(base64Encoded: images[0]))
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.png")
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == testImage.width)
    }

    @Test func fixedAddressAndLimits() {
        let limits = OllamaOCR.Limits()
        #expect(limits.state == .seconds(2))
        #expect(limits.launch == .seconds(30))
        #expect(limits.recognition == .seconds(60))
        #expect(limits.downloadIdle == .seconds(60))
        #expect(OllamaOCR.defaultBaseURL.absoluteString == "http://127.0.0.1:11434")
        #expect(OllamaOCR.defaultModelName == paddleModel)
        #expect(OllamaOCR.modelSize == 1_817_540_299)
        #expect(OllamaOCR.displayName == "PaddleOCR-VL 1.5")
    }
}

struct OllamaLinesTests {
    /// E1: split on line breaks, trim each line, drop empty ones.
    @Test func splitsTrimsAndDropsEmptyLines_E1() async throws {
        let server = try await readyServer(chat: .chat(["第一行\r\n", "\n  第二", "行  \n"]))
        let launcher = FakeLauncher()
        let phases = Phases()
        let result = try await ollama(server, launcher: launcher).lines(phases: phases)
        #expect(result.value == ["第一行", "第二行"])
        #expect(result.isComplete)
        #expect(phases.all == [.recognizing])
        #expect(launcher.count == 0)
    }

    /// The network may split anywhere, even inside a character's UTF-8 bytes.
    /// U+0085 and U+2028 need no escaping in JSON and must not end a stream line.
    @Test func contentSplitAnywhereIsUnaffected() async throws {
        let text = "表\u{85}格\u{2028}👩‍👩‍👧"
        var response = FakeOllama.Response.chat([text])
        response.chunks = response.chunks.joined().map { Data([$0]) }
        let server = try await readyServer(chat: response)
        #expect(try await ollama(server).lines().value == [text])
    }

    /// P5: a blank image gives no text, which is not a failure here.
    @Test func noTextIsAnEmptyCompleteResult_E1() async throws {
        let server = try await readyServer(chat: .chat(["", "\n"]))
        let result = try await ollama(server).lines()
        #expect(result.value.isEmpty)
        #expect(result.isComplete)
    }

    @Test func outputLimitGivesAnIncompleteResult_R5() async throws {
        let server = try await readyServer(chat: .chat(["前面的內容\n後"], reason: "length"))
        let result = try await ollama(server).lines()
        #expect(result.value == ["前面的內容", "後"])
        #expect(!result.isComplete)
    }
}

struct OllamaTablesTests {
    private func tables(_ output: String, reason: String? = "stop") async throws
        -> OllamaResult<[RecognizedTable]>
    {
        let server = try await readyServer(chat: .chat([output], reason: reason))
        return try await ollama(server).tables()
    }

    @Test func cellMarkersBecomeATable_E4() async throws {
        let result = try await tables("<fcel>名稱<fcel>數量<nl><fcel>蘋果<fcel>3<nl>")
        #expect(result.isComplete)
        #expect(result.value.map(grid) == [[["名稱", "數量"], ["蘋果", "3"]]])
        #expect(MarkdownTable.format(result.value, primaryLanguage: nil) == """
            | 名稱 | 數量 |
            | --- | --- |
            | 蘋果 | 3 |
            """)
    }

    /// R4: merged cells keep their text in the top-left slot; the rest stay empty.
    @Test func mergedCellsLeaveTheirOtherSlotsEmpty_E5() async throws {
        let result = try await tables("<fcel>項目<fcel>成本<lcel><nl><ucel><fcel>一月<fcel>二月<nl>")
        #expect(MarkdownTable.format(result.value, primaryLanguage: nil) == """
            | 項目 | 成本 |  |
            | --- | --- | --- |
            |  | 一月 | 二月 |
            """)
    }

    /// Real model output for merged cells, from Glyphnip's fixtures.
    @Test func realMergedCellOutputKeepsEveryColumn_R4() async throws {
        let output = "<fcel>项目<fcel>成本<lcel><nl><ucel><fcel>一月<fcel>二月<nl><fcel>伺服器<fcel>100<fcel>120<nl><fcel>網路<fcel>合併 50<lcel><nl>"
        let result = try await tables(output)
        #expect(result.value.map(grid) == [[
            ["项目", "成本", ""], ["", "一月", "二月"], ["伺服器", "100", "120"], ["網路", "合併 50", ""],
        ]])
    }

    @Test(arguments: [
        "<ecel><ecel><nl><ecel><ecel><nl>",
        "沒有任何標記的一段文字",
        "<fcel>甲<nl><fcel>乙<nl>",
        "",
    ])
    func outputWithoutAUsableTableGivesNoTables_E6(output: String) async throws {
        let result = try await tables(output)
        #expect(result.value.isEmpty)
        #expect(result.isComplete)
    }

    /// R4: text between rows splits tables and is not output; text before the
    /// first marker and after the last row is not output either.
    @Test func textBetweenRowsSplitsTables_E7() async throws {
        let result = try await tables("前言<fcel>a<fcel>b<nl>說明<fcel>c<fcel>d<nl>結尾")
        #expect(result.value.map(grid) == [[["a", "b"]], [["c", "d"]]])
        #expect(MarkdownTable.format(result.value, primaryLanguage: nil) == """
            | a | b |
            | --- | --- |

            | c | d |
            | --- | --- |
            """)
    }

    @Test func whitespaceBetweenRowsKeepsOneTable() async throws {
        let result = try await tables("<fcel>a<fcel>b<nl>\n <fcel>c<fcel>d<nl>")
        #expect(result.value.map(grid) == [[["a", "b"], ["c", "d"]]])
    }

    /// R4: single-column tables are dropped, other tables are kept.
    @Test func singleColumnTablesAreDroppedButOthersKept() async throws {
        let result = try await tables("<fcel>甲<nl><fcel>乙<nl>段落<fcel>a<fcel>b<nl>")
        #expect(result.value.map(grid) == [[["a", "b"]]])
    }

    /// R5: a row cut short keeps its cells; a marker cut in the middle is dropped.
    @Test(arguments: ["<fcel>a<fcel>b<nl><fcel>c", "<fcel>a<fcel>b<nl><fcel>c<fc", "<fcel>a<fcel>b<nl><fcel>c<"])
    func outputLimitKeepsTheRowCutShort_E8(output: String) async throws {
        let result = try await tables(output, reason: "length")
        #expect(!result.isComplete)
        #expect(MarkdownTable.format(result.value, primaryLanguage: nil) == """
            | a | b |
            | --- | --- |
            | c |  |
            """)
    }

    @Test func cellTextIsTrimmed() async throws {
        let result = try await tables("<fcel> a \n<fcel>b<nl>")
        #expect(result.value.map(grid) == [[["a", "b"]]])
    }
}

struct OllamaRepetitionTests {
    private static let unit = String(repeating: "重複的內容。", count: 16) + "abcd"  // 100 characters

    /// E14: the stream keeps sending the same 100 characters; stop and close
    /// the connection without waiting for the model to finish.
    @Test func repeatingOutputStopsAndClosesTheConnection_E14() async throws {
        #expect(Self.unit.count == 100)
        // 15 pieces reach the threshold; the server then keeps the connection
        // open, as if the model were still generating.
        let pieces = Array(repeating: Self.unit, count: 15)
        let server = try await readyServer(chat: .chat(pieces, reason: nil, ending: .hanging))
        await #expect(throws: OllamaOCRError.repetitive) { try await ollama(server).tables() }
        try await eventually { server.closedByClient == 1 }
    }

    /// E14: the threshold is 1,500 repeated characters.
    @Test func thresholdIsFifteenHundredCharacters_E14() async throws {
        let below = try await readyServer(chat: .chat(Array(repeating: Self.unit, count: 14)))
        #expect(try await ollama(below).lines().isComplete)

        let at = try await readyServer(chat: .chat(Array(repeating: Self.unit, count: 15)))
        await #expect(throws: OllamaOCRError.repetitive) { try await ollama(at).lines() }
    }

    /// R6: long units also need 8 repeats; units over 200 characters never count.
    /// Units use distinct characters so no shorter unit repeats inside them.
    @Test(arguments: [(200, 15, false), (200, 16, true), (201, 18, false)])
    func longUnitsNeedEightRepeats_R6(unitLength: Int, halves: Int, isRepetitive: Bool) async throws {
        let unit = String((0..<unitLength).map { Character(UnicodeScalar(0x4E00 + $0)!) })
        // `halves` half units: 15 → 7.5 repeats (1,500 characters), 16 → 8 repeats.
        let output = String(repeating: unit, count: halves / 2) + unit.prefix(unitLength / 2 * (halves % 2))
        let server = try await readyServer(chat: .chat([output]))
        if isRepetitive {
            await #expect(throws: OllamaOCRError.repetitive) { try await ollama(server).lines() }
        } else {
            #expect(try await ollama(server).lines().value == [output])
        }
    }

    /// R6 wins over R5: repetition that reaches the output limit is a failure.
    @Test func repetitionThatHitsTheOutputLimitIsStillRepetition() async throws {
        let server = try await readyServer(
            chat: .chat([String(repeating: "重複", count: 1_000)], reason: "length"))
        await #expect(throws: OllamaOCRError.repetitive) { try await ollama(server).lines() }
    }
}

struct OllamaTimeLimitTests {
    /// R5: content already received when the time runs out is kept.
    @Test func timeLimitWithContentGivesAnIncompleteResult_R5() async throws {
        let server = try await readyServer(
            chat: .chat(["已經讀到的內容\n"], reason: nil, ending: .hanging))
        let result = try await ollama(server, recognition: .milliseconds(500)).lines()
        #expect(result.value == ["已經讀到的內容"])
        #expect(!result.isComplete)
        try await eventually { server.closedByClient == 1 }
    }

    @Test func timeLimitWithAPartialTableGivesAnIncompleteResult_R5() async throws {
        let server = try await readyServer(
            chat: .chat(["<fcel>a<fcel>b<nl><fcel>c"], reason: nil, ending: .hanging))
        let result = try await ollama(server, recognition: .milliseconds(500)).tables()
        #expect(result.value.map(grid) == [[["a", "b"], ["c", ""]]])
        #expect(!result.isComplete)
    }

    /// E15: nothing usable before the time limit.
    @Test(arguments: [[], ["\n"]])
    func timeLimitWithoutContentTimesOut_E15(pieces: [String]) async throws {
        let server = try await readyServer(chat: .chat(pieces, reason: nil, ending: .hanging))
        await #expect(throws: OllamaOCRError.timedOut) {
            try await ollama(server, recognition: .milliseconds(300)).lines()
        }
        await #expect(throws: OllamaOCRError.timedOut) {
            try await ollama(server, recognition: .milliseconds(300)).tables()
        }
    }

    /// R8: in table mode, output that forms no usable table counts as no content.
    @Test func timeLimitWithoutAUsableTableTimesOut_R8() async throws {
        let server = try await readyServer(chat: .chat(["<fcel>a"], reason: nil, ending: .hanging))
        await #expect(throws: OllamaOCRError.timedOut) {
            try await ollama(server, recognition: .milliseconds(300)).tables()
        }
    }

    /// R8: the limit is the total time; steady output does not extend it.
    @Test func steadyOutputStillStopsAtTheLimit() async throws {
        let response = FakeOllama.Response.chat(
            (0..<1_000).map { "\($0)\n" }, reason: nil, ending: .hanging)
        let server = try await FakeOllama(chunkInterval: .milliseconds(20)) {
            $0.path == "/api/tags" ? .models(paddleModel) : response
        }
        let start = ContinuousClock.now
        let result = try await ollama(server, recognition: .milliseconds(500)).lines()
        #expect(!result.isComplete)
        #expect(result.value.prefix(2) == ["0", "1"])
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}

struct OllamaFailureTests {
    @Test func droppedConnectionFailsInsteadOfReturningPartialContent_R11() async throws {
        let server = try await readyServer(chat: .chat(["一部分"], reason: nil, ending: .dropped))
        await expectFailure({ _ = try await ollama(server).lines() }) { !$0.isEmpty }
    }

    @Test func missingDoneLineFails_R11() async throws {
        let server = try await readyServer(chat: .chat(["一部分"], reason: nil))
        await expectFailure({ _ = try await ollama(server).lines() }) { !$0.isEmpty }
    }

    @Test func unknownDoneReasonFails_R11() async throws {
        let server = try await readyServer(chat: .chat(["一部分"], reason: ""))
        await expectFailure({ _ = try await ollama(server).lines() }) { !$0.isEmpty }
    }

    /// An error after the response started still has HTTP status 200.
    @Test func errorInTheStreamCarriesOllamasReason_R11() async throws {
        var response = FakeOllama.Response.chat(["一部分"], reason: nil)
        response.chunks.append(Data(#"{"error":"model runner crashed"}"#.utf8))
        let server = try await readyServer(chat: response)
        await expectFailure({ _ = try await ollama(server).lines() }) {
            $0.contains("model runner crashed")
        }
    }

    @Test func httpErrorCarriesTheReason_R11() async throws {
        let server = try await readyServer(
            chat: .init(status: 500, chunks: [Data(#"{"error":"out of memory"}"#.utf8)]))
        await expectFailure({ _ = try await ollama(server).lines() }) { $0.contains("out of memory") }
        let silent = try await readyServer(chat: .init(status: 500))
        await expectFailure({ _ = try await ollama(silent).lines() }) { $0.contains("500") }
    }

    /// The reason is shown on screen, so it must not include recognized content.
    @Test func unreadableResponseDoesNotShowItsContent() async throws {
        let server = try await readyServer(chat: .init(chunks: [Data("機密內容\n".utf8)]))
        await expectFailure({ _ = try await ollama(server).lines() }) {
            !$0.isEmpty && !$0.contains("機密")
        }
    }
}

struct OllamaModelStateTests {
    @Test func installedWhenTheModelIsListed() async throws {
        let server = try await FakeOllama { _ in .models("other:latest", paddleModel) }
        #expect(await ollama(server).modelState() == .installed)
        #expect(server.requests.allSatisfy { $0.method == "GET" && $0.path == "/api/tags" })
        let other = try await FakeOllama { _ in .models("other:latest") }
        #expect(await ollama(other).modelState() == .missing)
    }

    /// Ollama matches model names case-insensitively, so the list may spell it differently.
    @Test func installedWhenTheListedNameDiffersOnlyInCase() async throws {
        let server = try await FakeOllama { _ in .models(paddleModel.lowercased()) }
        #expect(await ollama(server).modelState() == .installed)
    }

    @Test func modelStateNeverLaunchesOllama() async throws {
        let server = try await FakeOllama { _ in .init(ending: .dropped) }
        let launcher = FakeLauncher()
        #expect(await ollama(server, launcher: launcher).modelState() == .unknown)
        #expect(launcher.count == 0)
    }

    @Test func silentServerIsUnknownWithinTheLimit() async throws {
        let server = try await FakeOllama { _ in .init(ending: .hanging) }
        let start = ContinuousClock.now
        #expect(await ollama(server, state: .milliseconds(200)).modelState() == .unknown)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test(arguments: [
        // Looks normal; makes sure the status code is checked.
        FakeOllama.Response(status: 500, chunks: FakeOllama.Response.models(paddleModel).chunks),
        FakeOllama.Response(chunks: [Data("{}".utf8)]), FakeOllama.Response(ending: .dropped),
    ])
    func abnormalResponsesAreUnknown(response: FakeOllama.Response) async throws {
        let server = try await FakeOllama { _ in response }
        #expect(await ollama(server).modelState() == .unknown)
    }

    /// R10: only `/api/chat` decides that the model is missing; the model list
    /// only shows that Ollama answers, so a running Ollama is never launched.
    @Test func missingModelIsReportedByTheChatNotFound_E11() async throws {
        let server = try await FakeOllama { request in
            request.path == "/api/tags"
                ? .models("other:latest")
                : .init(status: 404, chunks: [Data(#"{"error":"model not found"}"#.utf8)])
        }
        let launcher = FakeLauncher()
        await #expect(throws: OllamaOCRError.modelMissing) {
            try await ollama(server, launcher: launcher).lines()
        }
        #expect(server.requests.map(\.path) == ["/api/tags", "/api/chat"])
        #expect(launcher.count == 0)
    }

    /// The list may spell the name differently (e.g. case) while chat accepts it.
    @Test func modelMissingFromTheListStillRecognizes_R10() async throws {
        let server = try await FakeOllama { request in
            request.path == "/api/tags" ? .models(paddleModel.lowercased()) : .chat(["完成"])
        }
        #expect(try await ollama(server).lines().value == ["完成"])
    }

    /// E11: `/api/chat` answers 404, e.g. the model was removed after the check.
    @Test func chatNotFoundMeansTheModelIsMissing_E11() async throws {
        let server = try await readyServer(
            chat: .init(status: 404, chunks: [Data(#"{"error":"model not found"}"#.utf8)]))
        await #expect(throws: OllamaOCRError.modelMissing) { try await ollama(server).tables() }
    }

    /// Ollama is running, so launching it again would not help (R7, R11).
    @Test(arguments: [
        FakeOllama.Response(status: 500, chunks: [Data(#"{"error":"permission denied"}"#.utf8)]),
        FakeOllama.Response(status: 503), FakeOllama.Response(chunks: [Data("{}".utf8)]),
    ])
    func errorsFromARunningOllamaDoNotLaunchIt(response: FakeOllama.Response) async throws {
        let server = try await FakeOllama { _ in response }
        let launcher = FakeLauncher()
        await expectFailure({
            _ = try await ollama(server, launcher: launcher, launch: .milliseconds(300)).lines()
        }) { !$0.isEmpty }
        #expect(launcher.count == 0)
    }
}

struct OllamaLaunchTests {
    /// R7: launch, wait until ready, then recognize the same image.
    @Test func launchesAndWaitsUntilReady_R7() async throws {
        let queriesAfterLaunch = Mutex(0)
        let isLaunched = Mutex(false)
        let server = try await FakeOllama { request in
            guard isLaunched.withLock({ $0 }) else { return .init(ending: .dropped) }
            guard request.path == "/api/tags" else { return .chat(["完成"]) }
            let isReady = queriesAfterLaunch.withLock {
                $0 += 1
                return $0 > 3
            }
            return isReady ? .models(paddleModel) : .init(ending: .dropped)
        }
        let launcher = FakeLauncher { isLaunched.withLock { $0 = true } }
        let phases = Phases()
        let result = try await ollama(server, launcher: launcher).lines(phases: phases)
        #expect(result.value == ["完成"])
        #expect(launcher.count == 1)
        #expect(phases.all == [.launchingOllama, .recognizing])
        #expect(server.requests.last?.path == "/api/chat")
    }

    @Test func missingModelAfterLaunch_R10() async throws {
        let isLaunched = Mutex(false)
        let server = try await FakeOllama { request in
            guard isLaunched.withLock({ $0 }) else { return .init(ending: .dropped) }
            return request.path == "/api/tags"
                ? .models("other:latest")
                : .init(status: 404, chunks: [Data(#"{"error":"model not found"}"#.utf8)])
        }
        let launcher = FakeLauncher { isLaunched.withLock { $0 = true } }
        await #expect(throws: OllamaOCRError.modelMissing) {
            try await ollama(server, launcher: launcher).lines()
        }
        #expect(server.requests.last?.path == "/api/chat")
    }

    /// R7: still no answer when the launch limit runs out.
    @Test(arguments: [FakeOllama.Ending.dropped, .hanging])
    func stillNotRespondingAfterLaunch_R7(ending: FakeOllama.Ending) async throws {
        let server = try await FakeOllama { _ in .init(ending: ending) }
        let phases = Phases()
        let start = ContinuousClock.now
        await #expect(throws: OllamaOCRError.notResponding) {
            try await ollama(server, state: .milliseconds(100), launch: .milliseconds(300))
                .lines(phases: phases)
        }
        #expect(phases.all == [.launchingOllama])
        #expect(ContinuousClock.now - start >= .milliseconds(300))
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// A single query must not stretch the wait beyond the launch limit.
    @Test func queriesDoNotExceedTheLaunchLimit_R7() async throws {
        let isLaunched = Mutex(false)
        let server = try await FakeOllama { _ in
            .init(ending: isLaunched.withLock { $0 } ? .hanging : .dropped)
        }
        let launcher = FakeLauncher { isLaunched.withLock { $0 = true } }
        let start = ContinuousClock.now
        await #expect(throws: OllamaOCRError.notResponding) {
            try await ollama(server, launcher: launcher, launch: .milliseconds(300)).lines()
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// The launch call may be slow while Ollama is already ready; still query once.
    @Test func slowLaunchCallStillQueries() async throws {
        let isLaunched = Mutex(false)
        let server = try await FakeOllama { request in
            guard isLaunched.withLock({ $0 }) else { return .init(ending: .dropped) }
            return request.path == "/api/tags" ? .models(paddleModel) : .chat(["完成"])
        }
        let launcher = FakeLauncher {
            isLaunched.withLock { $0 = true }
            try await Task.sleep(for: .milliseconds(700))
        }
        let result = try await ollama(server, launcher: launcher, launch: .milliseconds(500)).lines()
        #expect(result.value == ["完成"])
    }

    /// R9: the launcher reports that the Ollama app is missing.
    @Test func ollamaNotInstalled_R9() async throws {
        let server = try await FakeOllama { _ in .init(ending: .dropped) }
        let launcher = FakeLauncher { throw OllamaOCRError.notInstalled }
        await #expect(throws: OllamaOCRError.notInstalled) {
            try await ollama(server, launcher: launcher).tables()
        }
    }

    @Test func otherLaunchErrorsCarryTheReason() async throws {
        let server = try await FakeOllama { _ in .init(ending: .dropped) }
        let launcher = FakeLauncher { throw CocoaError(.executableLoad) }
        await expectFailure({ _ = try await ollama(server, launcher: launcher).lines() }) {
            !$0.isEmpty
        }
    }
}

/// `start()` backs the settings page's Start Ollama button (R15).
struct OllamaStartTests {
    @Test func waitsUntilOllamaResponds() async throws {
        let queriesAfterLaunch = Mutex(0)
        let isLaunched = Mutex(false)
        let server = try await FakeOllama { _ in
            guard isLaunched.withLock({ $0 }) else { return .init(ending: .dropped) }
            let count = queriesAfterLaunch.withLock {
                $0 += 1
                return $0
            }
            return count > 3 ? .models() : .init(ending: .dropped)
        }
        let launcher = FakeLauncher { isLaunched.withLock { $0 = true } }
        try await ollama(server, launcher: launcher).start()
        #expect(launcher.count == 1)
        #expect(queriesAfterLaunch.withLock { $0 } == 4)
    }

    /// R15: a running Ollama that answers with an error shows its reason
    /// instead of waiting for the launch limit.
    @Test func runningOllamaWithAnErrorShowsItsReason_R15() async throws {
        let server = try await FakeOllama { _ in
            .init(status: 500, chunks: [Data(#"{"error":"permission denied"}"#.utf8)])
        }
        // No Ollama app, e.g. `ollama serve` from the command line (R9).
        let launcher = FakeLauncher { throw OllamaOCRError.notInstalled }
        let start = ContinuousClock.now
        await expectFailure({ try await ollama(server, launcher: launcher).start() }) {
            $0.contains("permission denied")
        }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(launcher.count == 0)
    }

    /// R15: an Ollama that already answers is not launched again.
    @Test func runningOllamaIsNotLaunchedAgain() async throws {
        let server = try await FakeOllama { _ in .models() }
        let launcher = FakeLauncher()
        try await ollama(server, launcher: launcher).start()
        #expect(launcher.count == 0)
    }

    @Test func stillNotResponding() async throws {
        let server = try await FakeOllama { _ in .init(ending: .dropped) }
        await #expect(throws: OllamaOCRError.notResponding) {
            try await ollama(server, launch: .milliseconds(200)).start()
        }
    }

    @Test func ollamaNotInstalled() async throws {
        let server = try await FakeOllama { _ in .init(ending: .dropped) }
        let launcher = FakeLauncher { throw OllamaOCRError.notInstalled }
        await #expect(throws: OllamaOCRError.notInstalled) {
            try await ollama(server, launcher: launcher).start()
        }
    }
}

/// R13: a cancelled request closes its connection so Ollama stops generating.
struct OllamaCancellationTests {
    @Test func cancellingDuringRecognitionClosesTheConnection_R13() async throws {
        let server = try await readyServer(chat: .chat(["一部分"], reason: nil, ending: .hanging))
        let ocr = ollama(server)
        let task = Task { try await ocr.lines() }
        try await eventually { server.requests.last?.path == "/api/chat" }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        try await eventually { server.closedByClient == 1 }
    }

    /// Cancelled after all content arrived: no connection error, still no result.
    @Test func cancellingAfterTheContentArrivedGivesNoResult() async throws {
        let rows = (1...1_000).map { "<fcel>項目 \($0)<fcel>\($0 * 7)<nl>" }.joined()
        let server = try await readyServer(chat: .chat([rows]))
        let ocr = ollama(server)
        let start = ContinuousClock.now
        _ = try await ocr.tables()
        let duration = ContinuousClock.now - start

        // Parsing time varies by machine, so cancel at several fractions of a run.
        for tenths in 2...9 {
            let task = Task {
                _ = try await ocr.tables()
                return Task.isCancelled
            }
            try await Task.sleep(for: duration * tenths / 10)
            task.cancel()
            let returnedAfterCancellation = (try? await task.value) ?? false
            #expect(!returnedAfterCancellation)
        }
    }

    /// A cancelled state query looks like no answer; it must not launch Ollama.
    @Test(arguments: Entry.allCases)
    func cancellingTheStateQueryDoesNotLaunch(entry: Entry) async throws {
        let server = try await FakeOllama { _ in .init(ending: .hanging) }
        let launcher = FakeLauncher()
        let ocr = ollama(server, launcher: launcher)
        let task = Task { try await entry.run(ocr) }
        try await eventually { server.requests.count == 1 }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(launcher.count == 0)
    }

    /// Whatever the launch throws, a replaced capture reports cancellation.
    @Test(arguments: [
        OllamaOCRError.notInstalled as any Error, URLError(.cancelled), CocoaError(.userCancelled),
    ], Entry.allCases)
    func cancellingDuringLaunchIsNotAFailure(error: any Error, entry: Entry) async throws {
        let server = try await FakeOllama { _ in .init(ending: .dropped) }
        let launcher = FakeLauncher {
            try? await Task.sleep(for: .seconds(20))
            throw error
        }
        let ocr = ollama(server, launcher: launcher)
        let task = Task { try await entry.run(ocr) }
        try await eventually { launcher.count == 1 }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test(arguments: Entry.allCases)
    func cancellingWhileWaitingForLaunchStopsWaiting(entry: Entry) async throws {
        let server = try await FakeOllama { _ in .init(ending: .dropped) }
        let launcher = FakeLauncher()
        let ocr = ollama(server, launcher: launcher)
        let task = Task { try await entry.run(ocr) }
        try await eventually { launcher.count == 1 }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

/// R18: screenshots never leave this Mac.
struct OllamaLocalOnlyTests {
    @Test func doesNotFollowRedirects() async throws {
        let other = try await FakeOllama { _ in .chat(["outside"]) }
        let target = other.baseURL.absoluteString + "/api/chat"
        let server = try await readyServer(chat: .init(status: 307, headers: ["Location": target]))
        await #expect(throws: OllamaOCRError.self) { try await ollama(server).lines() }
        #expect(other.requests.isEmpty)
        // The other server does answer, otherwise the assertion above always holds.
        _ = try await URLSession.shared.data(from: URL(string: target)!)
        #expect(other.requests.count == 1)
    }

    @Test func stateQueryDoesNotFollowRedirects() async throws {
        let other = try await FakeOllama { _ in .models(paddleModel) }
        let target = other.baseURL.absoluteString + "/api/tags"
        let server = try await FakeOllama { _ in .init(status: 302, headers: ["Location": target]) }
        #expect(await ollama(server).modelState() == .unknown)
        #expect(other.requests.isEmpty)
    }

    /// `nil` means the system proxy; an empty dictionary disables it.
    @Test func connectionsUseNoProxyAndKeepNoData() throws {
        let configuration = OllamaOCR.configuration(idle: .seconds(2), total: .seconds(1))
        #expect(try #require(configuration.connectionProxyDictionary).isEmpty)
        #expect(configuration.urlCache == nil)
        #expect(configuration.timeoutIntervalForRequest == 2)
        #expect(configuration.timeoutIntervalForResource == 1)
        // The system default is 7 days; 0 means no limit.
        #expect(OllamaOCR.configuration(idle: .seconds(2), total: nil).timeoutIntervalForResource == 0)
    }
}

/// Both entries that may launch Ollama: recognition (R7) and the settings button (R15).
enum Entry: CaseIterable, Sendable {
    case recognize, start

    func run(_ ocr: OllamaOCR) async throws {
        switch self {
        case .recognize: _ = try await ocr.lines()
        case .start: try await ocr.start()
        }
    }
}

/// R19: the model writes some characters as HTML entities; give back the characters.
struct OllamaEntityTests {
    @Test func linesDecodeEntities_E20() async throws {
        let server = try await readyServer(chat: .chat(["Worked for 16s &gt;\n", "a &lt;b&gt; &amp; &quot;c&quot; &#39;d&#39; &#x41;&#66;&apos;\n"]))
        #expect(try await ollama(server).lines().value == ["Worked for 16s >", "a <b> & \"c\" 'd' AB'"])
    }

    /// Decoded once, so an escaped entity stays an entity; unknown names stay as written.
    @Test func decodesOnceAndKeepsUnknownNames() async throws {
        let server = try await readyServer(chat: .chat(["&amp;gt; &nbsp;x &foo; & &#xZZ; &#0; &#+65;"]))
        #expect(try await ollama(server).lines().value == ["&gt; &nbsp;x &foo; & &#xZZ; &#0; &#+65;"])
    }

    /// Cell markers are read before decoding, so `&lt;nl&gt;` is text, not a row break.
    @Test func tableCellsDecodeEntitiesAfterTheMarkers() async throws {
        let server = try await readyServer(chat: .chat(["<fcel>a &gt; b<fcel>&lt;nl&gt;<nl>"]))
        #expect(try await ollama(server).tables().value.map(grid) == [[["a > b", "<nl>"]]])
    }
}
