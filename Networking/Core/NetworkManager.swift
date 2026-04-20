//
//  NetworkManager.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public class NetworkManager {
   
    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let deviceSecret: String?
    private let logger: LogManager?
   
    public init(
        baseURL: URL,
        session: URLSession = .shared,
        deviceSecret: String? = nil,
        logger: LogManager? = nil
    ) {
        self.baseURL = baseURL
        self.session = session
        self.deviceSecret = deviceSecret
        self.logger = logger
       
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)
           
            let isoFormatter = ISO8601DateFormatter()
           
            // Try with fractional seconds
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFormatter.date(from: dateString) {
                return date
            }
           
            // Try without fractional seconds
            isoFormatter.formatOptions = [.withInternetDateTime]
            if let date = isoFormatter.date(from: dateString) {
                return date
            }
           
            // Fallback for space-separated format
            let fallbackFormatter = DateFormatter()
            fallbackFormatter.locale = Locale(identifier: "en_US_POSIX")
            fallbackFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            fallbackFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZZZZZ"
            if let date = fallbackFormatter.date(from: dateString) {
                return date
            }
           
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Cannot decode date string \(dateString)")
        }
       
        self.encoder = JSONEncoder()
    }
   
    // MARK: - WebSocket
    
    /// Creates and returns a new WebSocket connection for the given endpoint.
    /// - Parameter endpoint: The WebSocket endpoint configuration.
    /// - Returns: An actor-isolated WebSocketConnection.
    public func webSocket(endpoint: any WebSocketEndpoint) -> WebSocketConnection {
        let url = baseURL.appendingPathComponent(endpoint.path)
        return WebSocketConnection(
            url: url,
            endpoint: endpoint,
            session: session,
            encoder: encoder,
            decoder: decoder,
            deviceSecret: deviceSecret,
            logger: logger
        )
    }
   
    
    public func request<T: Decodable>(_ endpoint: any NetworkEndpoint) async throws -> T {
        let request = try buildRequest(for: endpoint)
        let (data, response) = try await session.data(for: request)
        try validateResponse(response)
       
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingFailed(error)
        }
    }
   
    
    public func request(_ endpoint: any NetworkEndpoint) async throws {
        let request = try buildRequest(for: endpoint)
        let (_, response) = try await session.data(for: request)
        try validateResponse(response)
    }
   
    public func requestRaw(_ endpoint: any NetworkEndpoint) async throws -> Data {
        let request = try buildRequest(for: endpoint)
        let (data, response) = try await session.data(for: request)
        try validateResponse(response)
        return data
    }
   
    
    private func buildRequest(for endpoint: any NetworkEndpoint) throws -> URLRequest {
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
       
        // Build headers (always force JSON content-type/accept)
        var headers = endpoint.headers ?? [:]
        headers["Content-Type"] = "application/json"
        headers["Accept"] = "application/json"
        request.allHTTPHeaderFields = headers
       
        if let body = endpoint.body {
            request.httpBody = try encoder.encode(AnyEncodable(body))
        }
       
        return request
    }
   
    private func validateResponse(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.unknown(URLError(.badServerResponse))
        }
       
        guard (200...299).contains(httpResponse.statusCode) else {
            throw NetworkError.serverError(statusCode: httpResponse.statusCode)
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
