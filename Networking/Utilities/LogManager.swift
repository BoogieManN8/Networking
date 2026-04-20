//
//  LogManager.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

/// A simple, thread-safe logger for the Networking package.
public final class LogManager: Sendable {
    
    public enum Level: String {
        case debug = "DEBUG"
        case info = "INFO"
        case error = "ERROR"
    }
    
    private let subsystem: String
    
    public init(subsystem: String = "Networking") {
        self.subsystem = subsystem
    }
    
    public func log(_ message: String, level: Level = .debug) {
        let timestamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
        print("[\(timestamp)] [\(subsystem)] [\(level.rawValue)] \(message)")
    }
}
