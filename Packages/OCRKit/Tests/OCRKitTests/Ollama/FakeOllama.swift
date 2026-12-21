import Foundation
import Network
import Synchronization

/// A local HTTP server inside the test process that stands in for Ollama.
/// Ported from Glyphnip.
///
/// Only paths under the random prefix in `baseURL` are answered and recorded,
/// because development tools may probe newly opened ports.
final class FakeOllama: Sendable {
    struct Request: Sendable {
        let method: String
        /// The path without the prefix, e.g. `/api/chat`.
        let path: String
        let body: Data
    }

    enum Ending: Sendable {
        /// Ends the response normally.
        case finished
        /// Closes the connection mid-response.
        case dropped
        /// Keeps the connection open without sending anything more.
        case hanging
    }

    struct Response: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        /// Each chunk is sent separately.
        var chunks: [Data] = []
        var ending = Ending.finished
    }

    private struct State {
        var requests: [Request] = []
        var closedByClient = 0
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "FakeOllama")
    private let prefix = "/" + UUID().uuidString
    private let state = Mutex(State())
    private let chunkInterval: Duration
    private let respond: @Sendable (Request) -> Response

    var requests: [Request] { state.withLock { $0.requests } }
    /// Connections closed by the client after a `hanging` response sent everything.
    var closedByClient: Int { state.withLock { $0.closedByClient } }
    var baseURL: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(prefix)")! }

    init(
        chunkInterval: Duration = .zero, respond: @escaping @Sendable (Request) -> Response
    ) async throws {
        self.chunkInterval = chunkInterval
        self.respond = respond
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: queue)
            receive(from: connection, buffer: Data())
        }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    ready.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    ready.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    deinit { listener.cancel() }

    private func receive(from connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let buffer = buffer + (data ?? Data())
            if let request = parse(buffer) {
                guard request.path.hasPrefix(prefix) else { return connection.cancel() }
                let known = Request(
                    method: request.method, path: String(request.path.dropFirst(prefix.count)),
                    body: request.body)
                state.withLock { $0.requests.append(known) }
                send(respond(known), over: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                receive(from: connection, buffer: buffer)
            }
        }
    }

    /// `nil` until the request is complete.
    private func parse(_ buffer: Data) -> Request? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
            .components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3 else { return nil }
        let length = lines.first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }
        let body = buffer[headerEnd.upperBound...]
        guard body.count >= length ?? 0 else { return nil }
        return Request(method: String(start[0]), path: String(start[1]), body: Data(body))
    }

    private func send(_ response: Response, over connection: NWConnection) {
        // Without Content-Type, URLSession buffers 512 bytes to sniff the type,
        // which differs from the real Ollama.
        var headers = [
            "Content-Type": "application/x-ndjson", "Transfer-Encoding": "chunked",
            "Connection": "close",
        ]
        headers.merge(response.headers) { $1 }
        let head =
            "HTTP/1.1 \(response.status) Test\r\n"
            + headers.map { "\($0): \($1)\r\n" }.joined() + "\r\n"
        connection.send(content: Data(head.utf8), completion: .idempotent)
        send(response.chunks.filter { !$0.isEmpty }[...], of: response, over: connection)
    }

    private func send(
        _ chunks: ArraySlice<Data>, of response: Response, over connection: NWConnection
    ) {
        guard let chunk = chunks.first else { return end(response, over: connection) }
        let size = Data((String(chunk.count, radix: 16) + "\r\n").utf8)
        connection.send(
            content: size + chunk + Data("\r\n".utf8),
            completion: .contentProcessed { [self] error in
                guard error == nil else { return connection.cancel() }
                let delay = chunkInterval / .seconds(1)
                queue.asyncAfter(deadline: .now() + delay) { [self] in
                    send(chunks.dropFirst(), of: response, over: connection)
                }
            })
    }

    private func end(_ response: Response, over connection: NWConnection) {
        switch response.ending {
        case .finished:
            connection.send(
                content: Data("0\r\n\r\n".utf8),
                completion: .contentProcessed { _ in connection.cancel() })
        case .dropped:
            connection.send(
                content: nil, completion: .contentProcessed { _ in connection.cancel() })
        case .hanging:
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) {
                [weak self] _, _, _, _ in
                self?.state.withLock { $0.closedByClient += 1 }
                connection.cancel()
            }
        }
    }
}

extension FakeOllama.Response {
    /// A response to `/api/tags`.
    static func models(_ names: String...) -> Self {
        let models = names.map { #"{"name":"\#($0)","size":1}"# }.joined(separator: ",")
        return Self(chunks: [Data(#"{"models":[\#(models)]}"#.utf8)])
    }

    /// Streams each line as is.
    static func lines(_ lines: String..., ending: FakeOllama.Ending = .finished) -> Self {
        Self(chunks: lines.map { Data(($0 + "\n").utf8) }, ending: ending)
    }

    /// An `/api/chat` stream. A `nil` reason omits the final `done` line.
    static func chat(
        _ pieces: [String], reason: String? = "stop", ending: FakeOllama.Ending = .finished
    ) -> Self {
        struct Line: Encodable {
            struct Message: Encodable { let role = "assistant", content: String }
            let message: Message
            let done: Bool
            let doneReason: String?
        }
        var lines = pieces.map {
            Line(message: .init(content: $0), done: false, doneReason: nil)
        }
        if let reason {
            lines.append(Line(message: .init(content: ""), done: true, doneReason: reason))
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let chunks = lines.map { try! encoder.encode($0) + Data("\n".utf8) }
        return Self(chunks: chunks, ending: ending)
    }
}
