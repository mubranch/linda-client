import Foundation

/// Minimal Socket.IO (Engine.IO v4, WebSocket transport) client for Open WebUI's
/// `/ws/socket.io` endpoint. Open WebUI streams replies, titles and status
/// updates as `events` messages to the signed-in user's room.
@Observable
final class SocketClient {
    private(set) var sessionId: String?
    private(set) var isConnected = false

    /// Called for every `events` payload: `{chat_id, message_id, data: {type, data}}`.
    var onEvent: ((JSONValue) -> Void)?
    /// Called for `events` the server waits on (tool confirmations, input requests). Call the reply once.
    var onCall: ((JSONValue, @escaping (JSONValue) -> Void) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var baseURL: URL?
    private var token: String?
    private var reconnectAttempt = 0
    private var stopped = true
    private var connectWaiters: [CheckedContinuation<Void, Never>] = []

    func connect(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
        stopped = false
        open()
    }

    func disconnect() {
        stopped = true
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        isConnected = false
        sessionId = nil
    }

    /// Returns once the socket has a session id (or after a short timeout).
    func waitUntilConnected(timeout: Duration = .seconds(5)) async {
        if sessionId != nil { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                await withCheckedContinuation { self.connectWaiters.append($0) }
            }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
        if sessionId == nil { flushWaiters() }
    }

    private func flushWaiters() {
        let waiters = connectWaiters
        connectWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func open() {
        guard let baseURL, !stopped else { return }
        var components = URLComponents(url: baseURL.appending(path: "/ws/socket.io/"), resolvingAgainstBaseURL: false)!
        components.scheme = baseURL.scheme == "https" ? "wss" : "ws"
        components.queryItems = [URLQueryItem(name: "EIO", value: "4"), URLQueryItem(name: "transport", value: "websocket")]
        let task = URLSession.shared.webSocketTask(with: components.url!)
        self.task = task
        task.resume()
        receive(on: task)
    }

    private func receive(on task: URLSessionWebSocketTask) {
        weak let weakSelf = self
        task.receive { result in
            Task { @MainActor in
                guard let self = weakSelf, self.task === task else { return }
                switch result {
                case .success(.string(let text)):
                    self.handle(text)
                    self.receive(on: task)
                case .success:
                    self.receive(on: task)
                case .failure:
                    self.scheduleReconnect()
                }
            }
        }
    }

    private func scheduleReconnect() {
        isConnected = false
        sessionId = nil
        task = nil
        guard !stopped else { return }
        reconnectAttempt += 1
        let delay = min(30.0, pow(2.0, Double(min(reconnectAttempt, 5))))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            self.open()
        }
    }

    private func write(_ text: String) {
        task?.send(.string(text)) { _ in }
    }

    private func emit(_ event: String, _ payload: JSONValue) {
        guard let data = try? JSONEncoder().encode(JSONValue.array([.string(event), payload])),
              let text = String(data: data, encoding: .utf8) else { return }
        write("42" + text)
    }

    private func handle(_ packet: String) {
        guard let type = packet.first else { return }
        let body = String(packet.dropFirst())
        switch type {
        case "0": // Engine.IO open → connect to the default namespace with our token.
            let auth = try? JSONEncoder().encode(JSONValue.object(["token": .string(token ?? "")]))
            write("40" + (auth.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"))
        case "2": // ping
            write("3")
        case "4": // Socket.IO message
            handleSocketIO(body)
        default:
            break
        }
    }

    private func handleSocketIO(_ body: String) {
        guard let kind = body.first else { return }
        let payload = String(body.dropFirst())
        switch kind {
        case "0": // namespace connected
            let json = try? JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8))
            sessionId = json?["sid"]?.string
            isConnected = true
            reconnectAttempt = 0
            emit("user-join", ["auth": ["token": .string(token ?? "")]])
            flushWaiters()
        case "2": // event, with an ack id in front when the server waits for an answer
            let ackDigits = payload.prefix { $0.isNumber }
            let rest = payload.dropFirst(ackDigits.count)
            guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(rest.utf8)),
                  json[0]?.string == "events", let data = json[1] else { return }
            if let ack = Int(ackDigits) {
                var answered = false
                let reply: (JSONValue) -> Void = { [weak self] value in
                    guard !answered, let encoded = try? JSONEncoder().encode(JSONValue.array([value])),
                          let text = String(data: encoded, encoding: .utf8) else { return }
                    answered = true
                    self?.write("43\(ack)" + text)
                }
                if let onCall { onCall(data, reply) } else { reply(.null) }
            } else {
                onEvent?(data)
            }
        case "4": // connect error (bad token)
            isConnected = false
        default:
            break
        }
    }
}
