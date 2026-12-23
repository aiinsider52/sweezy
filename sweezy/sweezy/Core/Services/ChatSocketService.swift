import Foundation

@MainActor
final class ChatSocketService {
    var onEvent: ((ChatSocketEvent) -> Void)?
    var onConnectionChange: ((Bool) -> Void)?

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var shouldRun = false
    private var isOpening = false
    private var reconnectAttempt = 0
    private var lastActivity = Date()
    private var lastTypingSent: [String: Date] = [:]
    private let makeRequest: () async -> URLRequest?

    init(makeRequest: @escaping () async -> URLRequest? = { await ChatAPI.refreshedWebSocketRequest() }) {
        self.makeRequest = makeRequest
    }

    func connect() {
        guard !shouldRun else { return }
        shouldRun = true
        Task { await openSocket() }
    }

    func reconnect() {
        guard shouldRun, socket == nil else { return }
        reconnectTask?.cancel()
        Task { await openSocket() }
    }

    func disconnect() {
        shouldRun = false
        receiveTask?.cancel()
        heartbeatTask?.cancel()
        reconnectTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        onConnectionChange?(false)
    }

    func sendTyping(conversationID: String, isTyping: Bool) {
        let now = Date()
        if isTyping, now.timeIntervalSince(lastTypingSent[conversationID] ?? .distantPast) < 0.75 { return }
        lastTypingSent[conversationID] = now
        let payload: [String: Any] = ["type": "typing", "conversation_id": conversationID, "is_typing": isTyping]
        guard let data = try? JSONSerialization.data(withJSONObject: payload), let text = String(data: data, encoding: .utf8) else { return }
        Task { try? await socket?.send(.string(text)) }
    }

    private func openSocket() async {
        guard shouldRun, socket == nil, !isOpening else { return }
        isOpening = true
        let request = await makeRequest()
        isOpening = false
        guard shouldRun, socket == nil, let request else { return }
        let task = URLSession.shared.webSocketTask(with: request)
        socket = task
        task.resume()
        lastActivity = Date()
        receiveTask = Task { [weak self] in await self?.receiveLoop(on: task) }
        heartbeatTask = Task { [weak self] in await self?.heartbeatLoop(on: task) }
    }

    // Both loops belong to one connection. A loop left over from an earlier one
    // must stop, never touch the connection that replaced it.

    private func receiveLoop(on task: URLSessionWebSocketTask) async {
        do {
            while shouldRun, task === socket {
                let message = try await task.receive()
                lastActivity = Date()
                let data: Data
                switch message {
                case .data(let value): data = value
                case .string(let value): data = Data(value.utf8)
                @unknown default: continue
                }
                if let event = try? ChatAPI.decoder.decode(ChatSocketEvent.self, from: data) {
                    reconnectAttempt = 0
                    if event.type == "connected" { onConnectionChange?(true) }
                    onEvent?(event)
                }
            }
        } catch {
            connectionDidClose(task)
        }
    }

    private func heartbeatLoop(on task: URLSessionWebSocketTask) async {
        do {
            while shouldRun, task === socket {
                // Throws when cancelled. Swallowing that would turn the pause into a busy loop.
                try await Task.sleep(for: .seconds(10))
                guard task === socket else { return }
                if Date().timeIntervalSince(lastActivity) > 22 { break }
                try await task.send(.string("{\"type\":\"ping\"}"))
            }
        } catch is CancellationError {
            return
        } catch {}
        connectionDidClose(task)
    }

    private func connectionDidClose(_ task: URLSessionWebSocketTask) {
        guard shouldRun, task === socket else { return }
        receiveTask?.cancel()
        heartbeatTask?.cancel()
        task.cancel(with: .goingAway, reason: nil)
        socket = nil
        onConnectionChange?(false)
        reconnectAttempt += 1
        let delay = min(8, pow(1.7, Double(min(reconnectAttempt, 5))))
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(delay))) != nil else { return }
            await self?.openSocket()
        }
    }
}
