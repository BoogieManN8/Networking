//
//  WebSocketError.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public enum WebSocketError: LocalizedError {
    case badURL
    case notConnected
    case sendFailed(Error)
    case receiveFailed(Error)
    case encodingFailed(Error)
    case decodingFailed(Error)
    case pingFailed(Error)
    case reconnectLimitReached(attempts: Int)
    case unknown(Error)
    
    public var errorDescription: String? {
        switch self {
        case .badURL:
            return "Invalid WebSocket URL"
        case .notConnected:
            return "Connection is not open"
        case .sendFailed(let error):
            return "Failed to send message: \(error.localizedDescription)"
        case .receiveFailed(let error):
            return "Failed to receive message: \(error.localizedDescription)"
        case .encodingFailed(let error):
            return "Failed to encode message: \(error.localizedDescription)"
        case .decodingFailed(let error):
            return "Failed to decode message: \(error.localizedDescription)"
        case .pingFailed(let error):
            return "Ping failed: \(error.localizedDescription)"
        case .reconnectLimitReached(let attempts):
            return "Maximum reconnection attempts reached (\(attempts))"
        case .unknown(let error):
            return "Unknown error: \(error.localizedDescription)"
        }
    }
}
