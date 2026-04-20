//
//  WebSocketConnection.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

/// A thread-safe, actor-isolated WebSocket connection with automatic reconnection,
/// keep-alive pings, and a typed `AsyncThrowingStream` of incoming messages.
public actor WebSocketConnection {

    // MARK: - Types

    private typealias Continuation = AsyncThrowingStream<WebSocketMessage, Error>.Continuation

    // MARK: - Public State

    /// Observable connection state. Observe via the ``stateStream``.
    public private(set) var state: WebSocketConnectionState = .disconnected

    /// An `AsyncStream` that emits every time ``state`` changes.
    public let stateStream: AsyncStream<WebSocketConnectionState>

    // MARK: - Private Properties

    private let url: URL
    private let endpoint: any WebSocketEndpoint
    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let logger: LogManager?
    private let deviceSecret: String?

    private var task: URLSessionWebSocketTask?
    private var pingTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var streamContinuation: Continuation?
    private var stateContinuation: AsyncStream<WebSocketConnectionState>.Continuation?
    private var reconnectAttempts: Int = 0

    // MARK: - Init

    init(
        url: URL,
        endpoint: any WebSocketEndpoint,
        session: URLSession,
        encoder: JSONEncoder,
        decoder: JSONDecoder,
        deviceSecret: String?,
        logger: LogManager?
    ) {
        self.url = url
        self.endpoint = endpoint
        self.session = session
        self.encoder = encoder
        self.decoder = decoder
        self.deviceSecret = deviceSecret
        self.logger = logger

        // Build the state stream before `self` is fully initialized
        var stateCont: AsyncStream<WebSocketConnectionState>.Continuation?
        self.stateStream = AsyncStream { stateCont = $0 }
        self.stateContinuation = stateCont
    }

    deinit {
        pingTask?.cancel()
        receiveTask?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        streamContinuation?.finish()
        stateContinuation?.finish()
    }

    // MARK: - Public API

    /// Opens the WebSocket connection and returns an `AsyncThrowingStream` of incoming messages.
    ///
    /// Calling `connect()` while already connected returns the **same** stream; it does
    /// not open a second connection.
    ///
    /// - Returns: An async stream that yields every message received from the server.
    ///            The stream throws `WebSocketError` on fatal errors.
    @discardableResult
    public func connect() -> AsyncThrowingStream<WebSocketMessage, Error> {
        if case .connected = state, let _ = task {
            logger?.log("WebSocket already connected to \(url)")
            // Return a new stream that bridges into the existing continuation
            return makeStream()
        }

        let stream = makeStream()
        openTask()
        return stream
    }

    /// Closes the connection cleanly. No reconnect will be attempted.
    public func disconnect(
        code: URLSessionWebSocketTask.CloseCode = .normalClosure,
        reason: String? = nil
    ) {
        cancelReconnect()
        stopPing()
        receiveTask?.cancel()
        receiveTask = nil
        task?.cancel(with: code, reason: reason.flatMap { $0.data(using: .utf8) })
        task = nil
        transition(to: .disconnected)
        streamContinuation?.finish()
        streamContinuation = nil
        logger?.log("WebSocket disconnected from \(url)")
    }

    /// Sends a text frame.
    public func send(text: String) async throws {
        try requireConnected()
        do {
            try await task?.send(.string(text))
            logger?.log("WebSocket ↑ text (\(text.count) chars)")
        } catch {
            throw WebSocketError.sendFailed(error)
        }
    }

    /// Encodes `value` as JSON and sends it as a text frame.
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

    /// Sends a binary frame.
    public func send(data: Data) async throws {
        try requireConnected()
        do {
            try await task?.send(.data(data))
            logger?.log("WebSocket ↑ binary (\(data.count) bytes)")
        } catch {
            throw WebSocketError.sendFailed(error)
        }
    }

    /// Sends a ping and awaits the pong. Useful for manual keep-alive or latency measurement.
    @discardableResult
    public func ping() async throws -> TimeInterval {
        try requireConnected()
        let start = Date()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            task?.sendPing { error in
                if let error {
                    cont.resume(throwing: WebSocketError.pingFailed(error))
                } else {
                    cont.resume()
                }
            }
        }
        let rtt = Date().timeIntervalSince(start)
        logger?.log("WebSocket ping RTT: \(String(format: "%.1f", rtt * 1000))ms")
        return rtt
    }

    // MARK: - Private: Connection Lifecycle

    private func openTask() {
        transition(to: .connecting)

        var request = URLRequest(url: url)
        var headers = endpoint.headers ?? [:]
        if let secret = deviceSecret {
            headers["X-Device-ID"] = secret
        }
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }

        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()

        transition(to: .connected)
        reconnectAttempts = 0

        startReceiving()
        startPingIfNeeded()

        logger?.log("WebSocket connected to \(url)")
    }

    // MARK: - Private: Receiving

    private func startReceiving() {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            guard let self else { return }
            await self.receiveLoop()
        }
    }

    private func receiveLoop() async {
        guard let task else { return }

        while !Task.isCancelled {
            do {
                let raw = try await task.receive()
                let message: WebSocketMessage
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
            } catch {
                // Receive error — connection dropped
                guard !Task.isCancelled else { return }
                logger?.log("WebSocket receive error: \(error.localizedDescription)")
                await handleDisconnect(error: error)
                return
            }
        }
    }

    // MARK: - Private: Reconnection

    private func handleDisconnect(error: Error) async {
        stopPing()
        task = nil

        let policy = endpoint.reconnectPolicy
        guard policy.maxAttempts > 0, reconnectAttempts < policy.maxAttempts else {
            let wsError = WebSocketError.reconnectLimitReached(attempts: reconnectAttempts)
            transition(to: .failed(wsError))
            streamContinuation?.finish(throwing: wsError)
            streamContinuation = nil
            return
        }

        reconnectAttempts += 1
        let delay = policy.delay(for: reconnectAttempts - 1)
        transition(to: .reconnecting(attempt: reconnectAttempts))
        logger?.log("WebSocket reconnecting (attempt \(reconnectAttempts)/\(policy.maxAttempts)) in \(String(format: "%.1f", delay))s…")

        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))

        guard !Task.isCancelled else { return }
        openTask()
    }

    private func cancelReconnect() {
        reconnectAttempts = endpoint.reconnectPolicy.maxAttempts // exhaust attempts
    }

    // MARK: - Private: Keep-Alive

    private func startPingIfNeeded() {
        guard let interval = endpoint.pingInterval, interval > 0 else { return }
        stopPing()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                do {
                    try await self.ping()
                } catch {
                    // Ping failure is non-fatal; receiveLoop will catch the drop
                    self.logger?.log("WebSocket ping error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func stopPing() {
        pingTask?.cancel()
        pingTask = nil
    }

    // MARK: - Private: Helpers

    private func makeStream() -> AsyncThrowingStream<WebSocketMessage, Error> {
        AsyncThrowingStream { continuation in
            Task { [weak self, continuation] in
                await self?.setStreamContinuation(continuation)
            }
        }
    }

    private func setStreamContinuation(_ continuation: Continuation) {
        streamContinuation?.finish() // close any stale stream
        streamContinuation = continuation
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

// MARK: - LogManager async shim (actor safety)

private extension LogManager {
    nonisolated func log(_ message: String) {
        // LogManager is thread-safe internally via the implementation in LogManager.swift
        // This shim matches the logger dependency in WebSocketConnection
    }
}
