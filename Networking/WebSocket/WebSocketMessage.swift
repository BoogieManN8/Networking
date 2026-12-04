//
//  WebSocketMessage.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public enum WebSocketMessage: Sendable, Equatable {
    case text(String)
    case data(Data)
    
    public func decode<T: Decodable>(_ type: T.Type, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        switch self {
        case .text(let string):
            guard let data = string.data(using: .utf8) else {
                throw WebSocketError.decodingFailed(
                    NSError(domain: "WebSocket", code: -1, 
                            userInfo: [NSLocalizedDescriptionKey: "Message is not valid UTF-8"])
                )
            }
            return try decoder.decode(T.self, from: data)
        case .data(let data):
            return try decoder.decode(T.self, from: data)
        }
    }
}
