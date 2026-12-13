import Foundation
import Network

// Only the OAuth callback is served, on an ephemeral loopback port while the browser is open.
@MainActor
final class LoginListener {
    private enum Event {
        case ready(UInt16)
        case callback(URL)
    }
    private let listener: NWListener
    private let (events, continuation) = AsyncThrowingStream<Event, Error>.makeStream()
    private var auth: ChatGPTAuth?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func authorize(
        registration: ChatGPTRegistration, open: (URL) -> Void
    ) async throws -> (ChatGPTAuth, ChatGPTAuth.Grant) {
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = self.listener.port { self.continuation.yield(.ready(port.rawValue)) }
                case .failed(let error): self.continuation.finish(throwing: error)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                connection.start(queue: .main)
                self?.read(connection, buffer: Data())
            }
        }
        let expiry = Task {
            try await Task.sleep(for: .seconds(300))
            continuation.finish(throwing: URLError(.timedOut))
        }
        listener.start(queue: .main)
        defer {
            expiry.cancel()
            listener.cancel()
            continuation.finish()
            auth = nil
        }
        for try await event in events {
            try Task.checkCancellation()
            switch event {
            case .ready(let port):
                auth = ChatGPTAuth(registration: registration, port: port)
                if let auth { open(auth.url) }
            case .callback(let url):
                guard let auth else { throw ChatGPTAuth.invalid }
                return (auth, try auth.grant(url))
            }
        }
        throw CancellationError()
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
            [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, let auth = self.auth, let data, error == nil, buffer.count + data.count <= 16_384
                else {
                    connection.cancel()
                    return
                }
                let bytes = buffer + data
                let request = String(decoding: bytes, as: UTF8.self)
                guard request.contains("\r\n\r\n") else {
                    if complete { connection.cancel() } else { self.read(connection, buffer: bytes) }
                    return
                }
                let url = Self.callback(request, for: auth)
                let status = url == nil ? "400 Bad Request" : "200 OK"
                let response =
                    "HTTP/1.1 \(status)\r\nConnection: close\r\nCache-Control: no-store\r\n"
                    + "Content-Type: text/plain; charset=utf-8\r\nReferrer-Policy: no-referrer\r\n\r\n"
                    + (url == nil ? "Invalid callback." : localized("请返回 Longterm。"))
                let continuation = self.continuation
                connection.send(
                    content: Data(response.utf8),
                    completion: .contentProcessed { _ in
                        connection.cancel()
                        if let url { continuation.yield(.callback(url)) }
                    })
            }
        }
    }

    static func callback(_ request: String, for auth: ChatGPTAuth) -> URL? {
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        let host = String(auth.callback.dropFirst("http://".count).prefix { $0 != "/" })
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/auth/callback?"),
            lines.contains(where: { $0.lowercased() == "host: " + host }),
            let url = URL(string: "http://" + host + parts[1]),
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            query.filter({ $0.name == "state" }).map(\.value) == [auth.state]
        else { return nil }
        return url
    }
}
