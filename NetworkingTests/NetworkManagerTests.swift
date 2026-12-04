//
//  NetworkManagerTests.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 04.12.26.
//

import XCTest
@testable import Networking

/// Answers every request in-process, so these tests never touch the network.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    
    /// Returns status and body for a request, or `nil` to never answer (used for cancellation).
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, Data)?)?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    
    override func startLoading() {
        Self.lastRequest = request
        guard let (status, body) = Self.handler?(request) else { return }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    
    override func stopLoading() {}
}

final class NetworkManagerTests: XCTestCase {
    
    struct Endpoint: NetworkEndpoint {
        var path = "items"
        var method: HTTPMethod = .get
        var headers: [String: String]? = nil
        var body: Encodable? = nil
    }
    
    struct Item: Codable, Equatable {
        let id: Int
    }
    
    struct BarongErrors: Decodable {
        let errors: [String]
    }
    
    var session: URLSession!
    
    override func setUp() {
        super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
        StubURLProtocol.handler = { _ in (200, Data(#"{"id":1}"#.utf8)) }
        StubURLProtocol.lastRequest = nil
    }
    
    struct HeaderAdapter: RequestAdapter {
        let name: String
        let value: String
        
        func adapt(_ request: URLRequest) async throws -> URLRequest {
            var request = request
            // Appends, so the order adapters ran in is visible in the header
            let current = request.value(forHTTPHeaderField: name).map { $0 + "," } ?? ""
            request.setValue(current + value, forHTTPHeaderField: name)
            return request
        }
    }
    
    private func makeManager(adapters: [any RequestAdapter] = []) -> NetworkManager {
        NetworkManager(baseURL: URL(string: "https://example.test/api")!, session: session, adapters: adapters)
    }
    
    func testDefaultHeaders() async throws {
        try await makeManager().request(Endpoint())
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertNil(request.value(forHTTPHeaderField: "Content-Type"))
        
        try await makeManager().request(Endpoint(method: .post, body: Item(id: 1)))
        XCTAssertEqual(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }
    
    func testCallerHeadersAreKept() async throws {
        let headers = ["Accept": "text/plain", "Content-Type": "application/x-www-form-urlencoded", "X-CSRF-Token": "abc"]
        try await makeManager().request(Endpoint(method: .post, headers: headers, body: Item(id: 1)))
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/plain")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-CSRF-Token"), "abc")
    }
    
    func testAdaptersRunInOrderAfterHeaders() async throws {
        let adapters = [HeaderAdapter(name: "X-Trace", value: "first"), HeaderAdapter(name: "X-Trace", value: "second")]
        try await makeManager(adapters: adapters).request(Endpoint(headers: ["X-Trace": "endpoint"]))
        XCTAssertEqual(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "X-Trace"), "endpoint,first,second")
    }
    
    func testDefaultDecoderReadsDates() throws {
        struct Stamp: Decodable { let at: Date }
        let decoder = NetworkManager.makeDefaultDecoder()
        for string in ["2026-04-21T10:00:00Z", "2026-04-21T10:00:00.123Z", "2026-04-21 10:00:00.000000+00:00"] {
            let stamp = try decoder.decode(Stamp.self, from: Data(#"{"at":"\#(string)"}"#.utf8))
            XCTAssertEqual(stamp.at.timeIntervalSince1970, 1776765600, accuracy: 1)
        }
    }
    
    func testDecodesResponse() async throws {
        let item: Item = try await makeManager().request(Endpoint())
        XCTAssertEqual(item, Item(id: 1))
    }
    
    func testServerErrorCarriesStatusAndBody() async {
        StubURLProtocol.handler = { _ in (401, Data(#"{"errors":["identity.session.missing_otp"]}"#.utf8)) }
        do {
            let _: Item = try await makeManager().request(Endpoint())
            XCTFail("Expected an error")
        } catch let error as NetworkError {
            guard case .serverError(let status, _) = error else { return XCTFail("Got \(error)") }
            XCTAssertEqual(status, 401)
            XCTAssertEqual(error.decodeBody(BarongErrors.self)?.errors, ["identity.session.missing_otp"])
        } catch {
            XCTFail("Got \(error)")
        }
    }
    
    func testDecodingFailureIsDistinct() async {
        StubURLProtocol.handler = { _ in (200, Data(#"{"name":"x"}"#.utf8)) }
        do {
            let _: Item = try await makeManager().request(Endpoint())
            XCTFail("Expected an error")
        } catch let error as NetworkError {
            guard case .decodingFailed = error else { return XCTFail("Got \(error)") }
            XCTAssertNil(error.decodeBody(BarongErrors.self))
        } catch {
            XCTFail("Got \(error)")
        }
    }
    
    func testCancellationMapsToCancelled() async {
        StubURLProtocol.handler = { _ in nil }
        let manager = makeManager()
        let task = Task { try await manager.requestRaw(Endpoint()) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch NetworkError.cancelled {
        } catch {
            XCTFail("Got \(error)")
        }
    }
}
