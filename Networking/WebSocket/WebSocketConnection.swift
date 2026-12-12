//
//  WebSocketConnection.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public actor WebSocketConnection {
    private typealias Continuation = AsyncThrowingStream<WebSocketMessage, Error>.Continuation

    public private(set) var state: WebSocketConnectionState = .disconnected

    public let stateStream: AsyncStream<WebSocketConnectionState>

    private let url: URL
    private let endpoint: any WebSocketEndpoint
    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let logger: LogManager?
    private let deviceSecret: String?
    private let adapters: [any RequestAdapter]

    private var task: URLSessionWebSocketTask?
    private var runTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var streamContinuation: Continuation?
    private var stateContinuation: AsyncStream<WebSocketConnectionState>.Continuation?
    private var subscriptions: [WebSocketMessage] = []
    private var reconnectAttempts: Int = 0

    init(
        url: URL,
        endpoint: any WebSocketEndpoint,
        session: URLSession,
        encoder: JSONEncoder,
        decoder: JSONDecoder,
        deviceSecret: String?,
        logger: LogManager?,
        adapters: [any RequestAdapter]
    ) {
        self.url = url
        self.endpoint = endpoint
        self.session = session
        self.encoder = encoder
        self.decoder = decoder
        self.deviceSecret = deviceSecret
        self.logger = logger
        self.adapters = adapters

        var stateCont: AsyncStream<WebSocketConnectionState>.Continuation?
        self.stateStream = AsyncStream { stateCont = $0 }
        self.stateContinuation = stateCont
    }

    deinit {
        runTask?.cancel()
        pingTask?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        streamContinuation?.finish()
        stateContinuation?.finish()
    }

    @discardableResult
    public func connect() -> AsyncThrowingStream<WebSocketMessage, Error> {
        let stream = makeStream()
        if runTask == nil {
            reconnectAttempts = 0
            runTask = Task { await self.run() }
        }
        return stream
    }

    public func disconnect(
        code: URLSessionWebSocketTask.CloseCode = .normalClosure,
        reason: String? = nil
    ) {
        runTask?.cancel()
        runTask = nil
        closeSocket(code: code, reason: reason.flatMap { $0.data(using: .utf8) })
        streamContinuation?.finish()
        streamContinuation = nil
        guard state != .disconnected else { return }
        transition(to: .disconnected)
        logger?.log("WebSocket disconnected from \(url)")
    }

    public func subscribe(_ message: WebSocketMessage) async {
        if !subscriptions.contains(message) {
            subscriptions.append(message)
        }
        guard state == .connected, let task else { return }
        do {
            try await task.send(message.raw)
        } catch {
            logger?.log("WebSocket subscribe send failed: \(error.localizedDescription)")
        }
    }

    public func removeSubscription(_ message: WebSocketMessage) {
        subscriptions.removeAll { $0 == message }
    }

    public func send(text: String) async throws {
        try requireConnected()
        do {
            try await task?.send(.string(text))
            logger?.log("WebSocket ↑ text (\(text.count) chars)")
        } catch {
            throw WebSocketError.sendFailed(error)
        }
    }

    public func send<T: Encodable & Sendable>(_ value: T) async throws {
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw WebSocketError.encodingFailed(error)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw WebSocketError.encodingFailed(
                NSError(domain: "WebSocket", code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Encoded data is not valid UTF-8"])
            )
        }
        try await send(text: text)
    }

    public func send(data: Data) async throws {
        try requireConnected()
        do {
            try await task?.send(.data(data))
            logger?.log("WebSocket ↑ binary (\(data.count) bytes)")
        } catch {
            throw WebSocketError.sendFailed(error)
        }
    }

    @discardableResult
    public func ping() async throws -> TimeInterval {
        try requireConnected()
        guard let task else { throw WebSocketError.notConnected }
        let start = Date()
        try await Self.sendPing(on: task, timeout: endpoint.pingInterval ?? 30)
        let rtt = Date().timeIntervalSince(start)
        logger?.log("WebSocket ping RTT: \(String(format: "%.1f", rtt * 1000))ms")
        return rtt
    }

    private func run() async {
        while !Task.isCancelled {
            do {
                let socket = try await open()
                try await receive(from: socket)
            } catch {
                guard !Task.isCancelled else { return }
                logger?.log("WebSocket error: \(error.localizedDescription)")
                closeSocket()

                let policy = endpoint.reconnectPolicy
                guard reconnectAttempts < policy.maxAttempts else {
                    let wsError = WebSocketError.reconnectLimitReached(attempts: reconnectAttempts)
                    transition(to: .failed(wsError))
                    streamContinuation?.finish(throwing: wsError)
                    streamContinuation = nil
                    runTask = nil
                    return
                }

                reconnectAttempts += 1
                let delay = policy.delay(for: reconnectAttempts - 1)
                transition(to: .reconnecting(attempt: reconnectAttempts))
                logger?.log("WebSocket reconnecting (attempt \(reconnectAttempts)/\(policy.maxAttempts)) in \(String(format: "%.1f", delay))s…")
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    private func open() async throws -> URLSessionWebSocketTask {
        if reconnectAttempts == 0 {
            transition(to: .connecting)
        }
        let request = try await handshakeRequest()
        try Task.checkCancellation()

        let socket = session.webSocketTask(with: request)
        task = socket
        socket.resume()

        try await Self.sendPing(on: socket, timeout: request.timeoutInterval)
        try Task.checkCancellation()

        reconnectAttempts = 0
        transition(to: .connected)
        logger?.log("WebSocket connected to \(url)")

        for message in subscriptions {
            try await socket.send(message.raw)
        }
        startKeepAlive(for: socket)
        return socket
    }

    private func handshakeRequest() async throws -> URLRequest {
        var request = URLRequest(url: url)
        endpoint.headers?.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        if let deviceSecret {
            request.setValue(deviceSecret, forHTTPHeaderField: "X-Device-ID")
        }
        for adapter in adapters {
            request = try await adapter.adapt(request)
        }
        return request
    }

    private func closeSocket(code: URLSessionWebSocketTask.CloseCode = .goingAway, reason: Data? = nil) {
        pingTask?.cancel()
        pingTask = nil
        task?.cancel(with: code, reason: reason)
        task = nil
    }

    private func receive(from socket: URLSessionWebSocketTask) async throws {
        while true {
            let message: WebSocketMessage
            let raw = try await socket.receive()
            try Task.checkCancellation()
            switch raw {
            case .string(let text):
                logger?.log("WebSocket ↓ text (\(text.count) chars)")
                message = .text(text)
            case .data(let data):
                logger?.log("WebSocket ↓ binary (\(data.count) bytes)")
                message = .data(data)
            @unknown default:
                continue
            }
            streamContinuation?.yield(message)
        }
    }

    private func startKeepAlive(for socket: URLSessionWebSocketTask) {
        guard let interval = endpoint.pingInterval, interval > 0 else { return }
        pingTask?.cancel()
        pingTask = Task { [logger] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled else { return }
                do {
                    try await Self.sendPing(on: socket, timeout: interval)
                } catch {
                    logger?.log("WebSocket ping error: \(error.localizedDescription)")
                    socket.cancel(with: .goingAway, reason: nil)
                    return
                }
            }
        }
    }

    private static func sendPing(on socket: URLSessionWebSocketTask, timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce(continuation)
            socket.sendPing { error in
                once.resume(throwing: error.map { WebSocketError.pingFailed($0) })
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                once.resume(throwing: WebSocketError.pingFailed(URLError(.timedOut)))
            }
        }
    }

    private func makeStream() -> AsyncThrowingStream<WebSocketMessage, Error> {
        var continuation: Continuation?
        let stream = AsyncThrowingStream<WebSocketMessage, Error> { continuation = $0 }
        streamContinuation?.finish()
        streamContinuation = continuation
        return stream
    }

    private func transition(to newState: WebSocketConnectionState) {
        state = newState
        stateContinuation?.yield(newState)
    }

    private func requireConnected() throws {
        guard case .connected = state, task != nil else {
            throw WebSocketError.notConnected
        }
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume(throwing error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        if let error {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
    }
}

private extension WebSocketMessage {
    var raw: URLSessionWebSocketTask.Message {
        switch self {
        case .text(let text): return .string(text)
        case .data(let data): return .data(data)
        }
    }
}

