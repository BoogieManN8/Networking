//
//  NetworkError.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import Foundation

public enum NetworkError: LocalizedError {
    case badURL
    case decodingFailed(Error)
    case serverError(statusCode: Int)
    case noData
    case unknown(Error)
   
    public var errorDescription: String? {
        switch self {
        case .badURL:
            return "Invalid URL"
        case .decodingFailed(let error):
            return "Decoding failed: \(error.localizedDescription)"
        case .serverError(let statusCode):
            return "Server error: \(statusCode)"
        case .noData:
            return "No data received"
        case .unknown(let error):
            return "Unknown error: \(error.localizedDescription)"
        }
    }
}
