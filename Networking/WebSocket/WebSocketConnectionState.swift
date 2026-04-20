//
//  WebSocketConnectionState.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public enum WebSocketConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case failed(WebSocketError)
    
    public static func == (lhs: WebSocketConnectionState, rhs: WebSocketConnectionState) -> Bool {
        switch (lhs, rhs) {
        case (.disconnected, .disconnected): return true
        case (.connecting, .connecting): return true
        case (.connected, .connected): return true
        case (.reconnecting(let l), .reconnecting(let r)): return l == r
        case (.failed(let l), .failed(let r)): return l.localizedDescription == r.localizedDescription
        default: return false
        }
    }
}
