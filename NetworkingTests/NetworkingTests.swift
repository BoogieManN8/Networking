//
//  NetworkingTests.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import XCTest
@testable import Networking

final class NetworkingTests: XCTestCase {
    
    struct Post: Codable, Equatable {
        let id: Int
        let title: String
        let body: String
        let userId: Int
    }
    
    enum JSONPlaceholderEndpoint: NetworkEndpoint {
        case getPosts
        case getPost(id: Int)
        
        var path: String {
            switch self {
            case .getPosts: return "posts"
            case .getPost(let id): return "posts/\(id)"
            }
        }
        
        var method: HTTPMethod {
            return .get
        }
    }
    
    var networkManager: NetworkManager!
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NETWORKING_LIVE_TESTS"] == "1", "Live network test, set NETWORKING_LIVE_TESTS=1")
        let baseURL = URL(string: "https://jsonplaceholder.typicode.com")!
        networkManager = NetworkManager(baseURL: baseURL)
    }
    
    func testFetchPosts() async throws {
        let posts: [Post] = try await networkManager.request(JSONPlaceholderEndpoint.getPosts)
        XCTAssertFalse(posts.isEmpty)
        XCTAssertNotNil(posts.first?.title)
    }
    
    func testFetchSinglePost() async throws {
        let post: Post = try await networkManager.request(JSONPlaceholderEndpoint.getPost(id: 1))
        XCTAssertEqual(post.id, 1)
        XCTAssertFalse(post.title.isEmpty)
    }
    
    func testRawRequest() async throws {
        let data = try await networkManager.requestRaw(JSONPlaceholderEndpoint.getPost(id: 1))
        XCTAssertFalse(data.isEmpty)
        
        let post = try JSONDecoder().decode(Post.self, from: data)
        XCTAssertEqual(post.id, 1)
    }
}
