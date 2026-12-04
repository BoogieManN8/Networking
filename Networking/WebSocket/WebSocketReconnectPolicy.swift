//
//  WebSocketReconnectPolicy.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public struct WebSocketReconnectPolicy: Sendable {
    public let maxAttempts: Int
    public let baseDelay: TimeInterval
    public let maxDelay: TimeInterval
    
    public init(
        maxAttempts: Int = 5,
        baseDelay: TimeInterval = 2.0,
        maxDelay: TimeInterval = 30.0
    ) {
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
    }
    
    public func delay(for attempt: Int) -> TimeInterval {
        let exponentialDelay = baseDelay * pow(2.0, Double(attempt))
        // Random 50-100% so many clients do not reconnect in lockstep
        return min(exponentialDelay, maxDelay) * Double.random(in: 0.5...1.0)
    }
    
    public static var standard: WebSocketReconnectPolicy {
        WebSocketReconnectPolicy()
    }
}
