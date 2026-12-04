//
//  WebSocketConnectionTests.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 04.12.26.
//

import XCTest
import Network
@testable import Networking

/// A websocket server on 127.0.0.1, so reconnect logic is tested without internet.
final class LocalWebSocketServer: @unchecked Sendable {
    
    /// Everything the server saw, shared with Network framework callbacks.
    private final class Log: @unchecked Sendable {
        let lock = NSLock()
        var connections: [NWConnection] = []
        var received: [String] = []
        var handshakeHeaders: [[String: String]] = []
        
        func locked<T>(_ body: (Log) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(self)
        }
    }
    
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LocalWebSocketServer")
    private let log = Log()
    private let answersKeepAlive: Bool
    
    /// - Parameter answersKeepAlive: When false, only the first ping on each connection gets a pong.
    init(answersKeepAlive: Bool = true) throws {
        self.answersKeepAlive = answersKeepAlive
        let log = self.log
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = false
        options.setClientRequestHandler(queue) { _, headers in
            log.locked { $0.handshakeHeaders.append(Dictionary(headers, uniquingKeysWith: { $1 })) }
            return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
    }
    
    deinit {
        listener.cancel()
        dropAll()
    }
    
    var received: [String] { log.locked { $0.received } }
    var handshakeHeaders: [[String: String]] { log.locked { $0.handshakeHeaders } }
    
    func url() async throws -> URL {
        for _ in 0..<100 {
            if let port = listener.port, port.rawValue != 0 {
                return URL(string: "ws://127.0.0.1:\(port.rawValue)")!
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw URLError(.cannotConnectToHost)
    }
    
    /// Closes every client connection, like a server restart.
    func dropAll() {
        let all = log.locked { log -> [NWConnection] in
            defer { log.connections.removeAll() }
            return log.connections
        }
        all.forEach { $0.cancel() }
    }
    
    private func accept(_ connection: NWConnection) {
        log.locked { $0.connections.append(connection) }
        connection.start(queue: queue)
        receive(on: connection, pings: 0)
    }
    
    private func receive(on connection: NWConnection, pings: Int) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, error == nil else { return }
            var pings = pings
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            switch metadata?.opcode {
            case .ping:
                pings += 1
                if pings == 1 || self.answersKeepAlive {
                    let pong = NWProtocolWebSocket.Metadata(opcode: .pong)
                    let context = NWConnection.ContentContext(identifier: "pong", metadata: [pong])
                    connection.send(content: data, contentContext: context, completion: .idempotent)
                }
            case .text:
                if let data, let text = String(data: data, encoding: .utf8) {
                    self.log.locked { $0.received.append(text) }
                }
            default:
                break
            }
            self.receive(on: connection, pings: pings)
        }
    }
}

final class WebSocketConnectionTests: XCTestCase {
    
    struct Endpoint: WebSocketEndpoint {
        var path: String { "" }
        var pingInterval: TimeInterval? = nil
        var reconnectPolicy = WebSocketReconnectPolicy(maxAttempts: 5, baseDelay: 0.05, maxDelay: 0.1)
    }
    
    struct TokenAdapter: RequestAdapter {
        func adapt(_ request: URLRequest) async throws -> URLRequest {
            var request = request
            request.setValue("csrf-1", forHTTPHeaderField: "X-CSRF-Token")
            return request
        }
    }
    
    private func makeConnection(_ url: URL, endpoint: Endpoint = Endpoint(), adapters: [any RequestAdapter] = []) -> WebSocketConnection {
        NetworkManager(baseURL: url, session: URLSession(configuration: .ephemeral), adapters: adapters)
            .webSocket(endpoint: endpoint)
    }
    
    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<250 {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }
    
    func testQueryItemsReachTheHandshakeURL() async throws {
        struct Streams: WebSocketEndpoint {
            var path: String { "api/v2/ws/public" }
            var queryItems: [URLQueryItem]? { [URLQueryItem(name: "stream", value: "btcusdt.trades")] }
            var pingInterval: TimeInterval? { nil }
            var reconnectPolicy: WebSocketReconnectPolicy { WebSocketReconnectPolicy(maxAttempts: 0) }
        }
        final class Capture: RequestAdapter, @unchecked Sendable {
            let lock = NSLock()
            var url: URL?
            func adapt(_ request: URLRequest) async throws -> URLRequest {
                lock.withLock { url = request.url }
                throw URLError(.cancelled)
            }
        }
        let capture = Capture()
        let connection = NetworkManager(baseURL: URL(string: "ws://127.0.0.1:1")!, adapters: [capture]).webSocket(endpoint: Streams())
        await connection.connect()
        let captured = await eventually { capture.lock.withLock { capture.url } != nil }
        XCTAssertTrue(captured)
        XCTAssertEqual(capture.lock.withLock { capture.url?.absoluteString }, "ws://127.0.0.1:1/api/v2/ws/public?stream=btcusdt.trades")
        await connection.disconnect()
    }

    func testReconnectDelayHasJitterWithinBounds() {
        let policy = WebSocketReconnectPolicy(maxAttempts: 5, baseDelay: 2, maxDelay: 30)
        for _ in 0..<200 {
            XCTAssert((1.0...2.0).contains(policy.delay(for: 0)))
            XCTAssert((4.0...8.0).contains(policy.delay(for: 2)))
            XCTAssert((15.0...30.0).contains(policy.delay(for: 10)))
        }
        let delays = Set((0..<20).map { _ in policy.delay(for: 3) })
        XCTAssertGreaterThan(delays.count, 1)
    }
    
    func testHandshakeUsesAdaptersAndResubscribesAfterReconnect() async throws {
        let server = try LocalWebSocketServer()
        let connection = makeConnection(try await server.url(), adapters: [TokenAdapter()])
        await connection.subscribe(.text("sub-a"))
        await connection.subscribe(.text("sub-a")) // stored once
        _ = await connection.connect()
        
        let connected = await eventually { server.received == ["sub-a"] }
        XCTAssertTrue(connected)
        XCTAssertEqual(server.handshakeHeaders.first?["X-CSRF-Token"], "csrf-1")
        
        await connection.subscribe(.text("sub-b"))
        let subscribedLive = await eventually { server.received == ["sub-a", "sub-b"] }
        XCTAssertTrue(subscribedLive)
        await connection.removeSubscription(.text("sub-b"))
        
        server.dropAll()
        let resubscribed = await eventually { server.received == ["sub-a", "sub-b", "sub-a"] }
        XCTAssertTrue(resubscribed, "Got \(server.received)")
        XCTAssertEqual(server.handshakeHeaders.count, 2)
        let state = await connection.state
        XCTAssertEqual(state, .connected)
        await connection.disconnect()
    }
    
    func testUnansweredKeepAliveReconnects() async throws {
        let server = try LocalWebSocketServer(answersKeepAlive: false)
        let connection = makeConnection(try await server.url(), endpoint: Endpoint(pingInterval: 0.2))
        _ = await connection.connect()
        let reconnected = await eventually { server.handshakeHeaders.count >= 2 }
        XCTAssertTrue(reconnected)
        await connection.disconnect()
    }
    
    func testDisconnectIsRepeatableAndConnectReopens() async throws {
        let server = try LocalWebSocketServer()
        let connection = makeConnection(try await server.url())
        let stream = await connection.connect()
        let connected = await eventually { await connection.state == .connected }
        XCTAssertTrue(connected)
        
        await connection.disconnect()
        await connection.disconnect()
        let state = await connection.state
        XCTAssertEqual(state, .disconnected)
        for try await _ in stream {} // finishes without throwing
        
        _ = await connection.connect()
        let reconnected = await eventually { await connection.state == .connected }
        XCTAssertTrue(reconnected)
        XCTAssertEqual(server.handshakeHeaders.count, 2)
        await connection.disconnect()
    }
    
    func testGivesUpAfterMaxAttempts() async throws {
        // Grab a free port, then close it so nothing listens there
        let server = try LocalWebSocketServer()
        let url = try await server.url()
        _ = consume server
        let endpoint = Endpoint(reconnectPolicy: WebSocketReconnectPolicy(maxAttempts: 2, baseDelay: 0.01, maxDelay: 0.01))
        let connection = makeConnection(url, endpoint: endpoint)
        do {
            for try await _ in await connection.connect() {}
            XCTFail("Expected the stream to throw")
        } catch WebSocketError.reconnectLimitReached(let attempts) {
            XCTAssertEqual(attempts, 2)
        }
        
        // After giving up, connect() starts over
        let state = await connection.state
        guard case .failed = state else { return XCTFail("Got \(state)") }
        _ = await connection.connect()
        let retrying = await eventually { await connection.state != state }
        XCTAssertTrue(retrying)
        await connection.disconnect()
    }
}
