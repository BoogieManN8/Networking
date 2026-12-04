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
    
    private func makeManager() -> NetworkManager {
        NetworkManager(baseURL: URL(string: "https://example.test/api")!, session: session)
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
