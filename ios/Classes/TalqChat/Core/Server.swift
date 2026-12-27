import Foundation
import Network

/// Stops a stream when it is let go.
@MainActor
final class Listening {
    private var onStop: (() -> Void)?
    init(_ onStop: @escaping () -> Void) { self.onStop = onStop }
    func stop() { onStop?(); onStop = nil }
}

/// What the chat needs from the network. Tests use one of their own.
@MainActor
protocol Server: AnyObject {
    var token: String? { get set }
    /// Whether live updates are coming in.
    var onConnection: ((Bool) -> Void)? { get set }
    /// The live connection was turned away, as with an old session.
    var onRefused: (() -> Void)? { get set }
    /// The phone has a network again.
    var onNetworkBack: (() -> Void)? { get set }
    func ask(_ query: String, _ variables: JSON) async throws -> JSON
    func upload(_ file: URL, type: String) async throws -> String
    func listen(_ query: String, _ variables: JSON, onData: @escaping (JSON) -> Void) -> Listening
    /// Opens the live connection, or closes it.
    func setLive(_ isLive: Bool)
    /// Opens it again, with the session of now.
    func reconnect()
}

@MainActor
final class TalqServer: Server {
    var token: String?
    var onConnection: ((Bool) -> Void)? { didSet { live.onChange = onConnection } }
    var onRefused: (() -> Void)? { didSet { live.onRefused = onRefused } }

    var onNetworkBack: (() -> Void)?

    private let apiKey: String
    private let address: URL
    private let session: URLSession
    private let live: LiveConnection
    private let path = NWPathMonitor()
    private var hasNetwork = true

    init(apiKey: String, address: URL) {
        self.apiKey = apiKey
        self.address = address
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
        var socket = URLComponents(url: address.appendingPathComponent("graphql"), resolvingAgainstBaseURL: false)!
        socket.scheme = address.scheme == "http" ? "ws" : "wss"
        live = LiveConnection(url: socket.url!)
        live.headers = { [weak self] in self?.headers ?? [:] }
        path.pathUpdateHandler = { [weak self] path in
            let hasNetwork = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(hasNetwork) }
        }
        path.start(queue: .global(qos: .utility))
    }

    deinit { path.cancel() }

    private func networkChanged(_ new: Bool) {
        guard hasNetwork != new else { return }
        hasNetwork = new
        if new { onNetworkBack?() }
    }

    private var headers: [String: String] {
        var all = ["X-Api-Key": apiKey]
        if let token { all["Authorization"] = "Bearer \(token)" }
        return all
    }

    private func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: address.appendingPathComponent(path))
        request.httpMethod = "POST"
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        return request
    }

    func ask(_ query: String, _ variables: JSON) async throws -> JSON {
        var request = request("graphql")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = try? JSONSerialization.jsonObject(with: data) as? JSON
        if let errors = body?["errors"] as? [JSON], let first = errors.first {
            throw TalqError(server: first["message"] as? String ?? "")
        }
        if status >= 500 || status == 408 || status == 429 { throw TalqError(.network) }
        if status == 401 { throw TalqError(.sessionExpired) }
        guard let answer = body?["data"] as? JSON else { throw TalqError(.unknown) }
        return answer
    }

    func upload(_ file: URL, type: String) async throws -> String {
        let edge = "talq-\(UUID().uuidString)"
        var request = request("upload")
        request.timeoutInterval = 120
        request.setValue("multipart/form-data; boundary=\(edge)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(edge)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(file.lastPathComponent)\"\r\nContent-Type: \(type)\r\n\r\n".utf8)
        body.append(try await Task.detached { try Data(contentsOf: file) }.value)
        body.append(Data("\r\n--\(edge)--\r\n".utf8))
        let (data, response) = try await session.upload(for: request, from: body)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: break
        case 401: throw TalqError(.sessionExpired)
        case 413: throw TalqError(.fileTooLarge)
        case 415: throw TalqError(.unsupportedFile)
        case 408, 429, 500...: throw TalqError(.network)
        default: throw TalqError(TalqError(server: String(data: data, encoding: .utf8) ?? ""), otherwise: .uploadFailed)
        }
        guard let url = (try? JSONSerialization.jsonObject(with: data) as? JSON)?["url"] as? String, !url.isEmpty else {
            throw TalqError(.uploadFailed)
        }
        return url
    }

    func listen(_ query: String, _ variables: JSON, onData: @escaping (JSON) -> Void) -> Listening {
        live.listen(query, variables, onData: onData)
    }

    func setLive(_ isLive: Bool) { isLive ? live.open() : live.close() }
    func reconnect() { live.restart() }
}

/// One socket for every live update. It comes back by itself after a drop, and
/// starts every stream again.
@MainActor
final class LiveConnection {
    var headers: () -> [String: String] = { [:] }
    var onChange: ((Bool) -> Void)?
    var onRefused: (() -> Void)?

    private struct Stream {
        let query: String
        let variables: JSON
        let onData: (JSON) -> Void
    }

    private let url: URL
    private let session = URLSession(configuration: .ephemeral)
    private var streams: [String: Stream] = [:]
    private var ids = 0
    private var socket: URLSessionWebSocketTask?
    private var isWanted = false
    private var isUp = false
    private var tries = 0
    /// Closed before it was let in, one time after another.
    private var refusals = 0
    private var lastHeard = Date()
    private var reading: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var waiting: Task<Void, Never>?

    init(url: URL) { self.url = url }

    func open() {
        if isWanted { return restart() }
        isWanted = true
        tries = 0
        connect()
    }

    func close() {
        isWanted = false
        hangUp()
    }

    func restart() {
        guard isWanted else { return }
        hangUp()
        tries = 0
        connect()
    }

    func listen(_ query: String, _ variables: JSON, onData: @escaping (JSON) -> Void) -> Listening {
        ids += 1
        let id = "\(ids)"
        streams[id] = Stream(query: query, variables: variables, onData: onData)
        if isUp { start(id) }
        return Listening { [weak self] in
            guard let self, self.streams.removeValue(forKey: id) != nil else { return }
            if self.isUp { self.send(["id": id, "type": "complete"]) }
        }
    }

    private func connect() {
        guard isWanted, socket == nil else { return }
        let socket = session.webSocketTask(with: url, protocols: ["graphql-transport-ws"])
        socket.maximumMessageSize = 8 << 20
        self.socket = socket
        lastHeard = Date()
        socket.resume()
        send(["type": "connection_init", "payload": headers()])
        reading = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await socket.receive()
                    guard let self, self.socket === socket else { return }
                    self.heard(message)
                } catch {
                    guard let self, self.socket === socket else { return }
                    self.dropped(code: socket.closeCode.rawValue)
                    return
                }
            }
        }
        // a line can go dead without anyone hanging up
        watching = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard !Task.isCancelled, let self, self.socket === socket else { return }
                if Date().timeIntervalSince(self.lastHeard) > 30 { return self.dropped(code: 0) }
                self.send(["type": "ping"])
            }
        }
    }

    private func hangUp() {
        reading?.cancel()
        watching?.cancel()
        waiting?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        setUp(false)
    }

    private func dropped(code: Int) {
        let wasUp = isUp
        hangUp()
        guard isWanted else { return }
        refusals = !wasUp && code > 0 ? refusals + 1 : 0
        if [4400, 4401, 4403].contains(code) || refusals >= 2 {
            refusals = 0
            onRefused?()
        }
        guard isWanted, socket == nil else { return }
        let wait = min(pow(2, Double(tries)), 15) + .random(in: 0...1)
        tries += 1
        waiting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if !Task.isCancelled { self?.connect() }
        }
    }

    private func heard(_ message: URLSessionWebSocketTask.Message) {
        lastHeard = Date()
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let raw): data = raw
        @unknown default: return
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? JSON else { return }
        switch json["type"] as? String {
        case "connection_ack":
            tries = 0
            refusals = 0
            setUp(true)
            streams.keys.forEach(start)
        case "ping": send(["type": "pong"])
        case "next":
            guard let id = json["id"] as? String, let answer = (json["payload"] as? JSON)?["data"] as? JSON else { return }
            streams[id]?.onData(answer)
        case "error", "complete":
            // the server ended it, so ask again after a moment
            guard let id = json["id"] as? String, streams[id] != nil else { return }
            let socket = socket
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.isUp, self.socket === socket, self.streams[id] != nil else { return }
                self.start(id)
            }
        default: break
        }
    }

    private func start(_ id: String) {
        guard let stream = streams[id] else { return }
        send(["id": id, "type": "subscribe", "payload": ["query": stream.query, "variables": stream.variables]])
    }

    private func setUp(_ value: Bool) {
        guard isUp != value else { return }
        isUp = value
        onChange?(value)
    }

    private func send(_ json: JSON) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: json), let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { _ in }
    }
}
