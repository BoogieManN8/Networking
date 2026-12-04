//
//  NetworkManager.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public final class NetworkManager: Sendable {
   
    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let deviceSecret: String?
    private let logger: LogManager?
    private let adapters: [any RequestAdapter]
   
    /// - Parameters:
    ///   - decoder: Defaults to a decoder that reads ISO 8601 dates with or without fractional seconds.
    ///   - encoder: Defaults to a plain `JSONEncoder`.
    ///   - adapters: Applied in order to every request and websocket handshake.
    public init(
        baseURL: URL,
        session: URLSession = .shared,
        decoder: JSONDecoder? = nil,
        encoder: JSONEncoder? = nil,
        deviceSecret: String? = nil,
        logger: LogManager? = nil,
        adapters: [any RequestAdapter] = []
    ) {
        self.baseURL = baseURL
        self.session = session
        self.decoder = decoder ?? Self.makeDefaultDecoder()
        self.encoder = encoder ?? JSONEncoder()
        self.deviceSecret = deviceSecret
        self.logger = logger
        self.adapters = adapters
    }
   
    static func makeDefaultDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)
            if let date = DateFormats.parse(dateString) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Cannot decode date string \(dateString)")
        }
        return decoder
    }
   
    // MARK: - WebSocket
    
    /// Creates and returns a new WebSocket connection for the given endpoint.
    /// - Parameter endpoint: The WebSocket endpoint configuration.
    /// - Returns: An actor-isolated WebSocketConnection.
    public func webSocket(endpoint: any WebSocketEndpoint) -> WebSocketConnection {
        var url = baseURL.appendingPathComponent(endpoint.path)
        if let queryItems = endpoint.queryItems, !queryItems.isEmpty,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: true) {
            components.queryItems = queryItems
            url = components.url ?? url
        }
        return WebSocketConnection(
            url: url,
            endpoint: endpoint,
            session: session,
            encoder: encoder,
            decoder: decoder,
            deviceSecret: deviceSecret,
            logger: logger,
            adapters: adapters
        )
    }
   
    
    public func request<T: Decodable>(_ endpoint: any NetworkEndpoint) async throws -> T {
        let data = try await requestRaw(endpoint)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingFailed(error)
        }
    }
   
    
    public func request(_ endpoint: any NetworkEndpoint) async throws {
        _ = try await requestRaw(endpoint)
    }
   
    public func requestRaw(_ endpoint: any NetworkEndpoint) async throws -> Data {
        let request = try await buildRequest(for: endpoint)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw NetworkError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw NetworkError.cancelled
        }
        try validateResponse(response, data: data)
        return data
    }
   
    
    private func buildRequest(for endpoint: any NetworkEndpoint) async throws -> URLRequest {
        var url = baseURL.appendingPathComponent(endpoint.path)
       
        // Add query items if any
        if let queryItems = endpoint.queryItems, !queryItems.isEmpty {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
            components?.queryItems = queryItems
            if let queryURL = components?.url {
                url = queryURL
            }
        }
       
        guard !url.absoluteString.isEmpty else {
            throw NetworkError.badURL
        }
       
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
       
        // JSON by default; caller headers win
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        endpoint.headers?.forEach { request.setValue($1, forHTTPHeaderField: $0) }
       
        if let body = endpoint.body {
            request.httpBody = try encoder.encode(AnyEncodable(body))
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
       
        for adapter in adapters {
            request = try await adapter.adapt(request)
        }
        return request
    }
   
    private func validateResponse(_ response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.unknown(URLError(.badServerResponse))
        }
       
        guard (200...299).contains(httpResponse.statusCode) else {
            throw NetworkError.serverError(statusCode: httpResponse.statusCode, body: data)
        }
    }
}


private struct AnyEncodable: Encodable {
    private let encodeClosure: (Encoder) throws -> Void
   
    init(_ wrapped: Encodable) {
        self.encodeClosure = { encoder in
            try wrapped.encode(to: encoder)
        }
    }
   
    func encode(to encoder: Encoder) throws {
        try encodeClosure(encoder)
    }
}

/// Date formatters are expensive to create, so they are built once and shared.
/// Formatters are thread-safe for parsing on all supported OS versions.
private enum DateFormats {
    nonisolated(unsafe) static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    
    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    
    // Space-separated fallback, e.g. "2026-04-21 10:00:00.000000+00:00"
    static let fallback: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZZZZZ"
        return formatter
    }()
    
    static func parse(_ string: String) -> Date? {
        isoFractional.date(from: string) ?? iso.date(from: string) ?? fallback.date(from: string)
    }
}
