//
//  WebSocketEndpoint.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public protocol WebSocketEndpoint: Sendable {
    var path: String { get }
    var headers: [String: String]? { get }
    var queryItems: [URLQueryItem]? { get }
    var pingInterval: TimeInterval? { get }
    var reconnectPolicy: WebSocketReconnectPolicy { get }
}

public extension WebSocketEndpoint {
    var headers: [String: String]? { nil }
    var queryItems: [URLQueryItem]? { nil }
    var pingInterval: TimeInterval? { 30.0 }
    var reconnectPolicy: WebSocketReconnectPolicy { .standard }
}
