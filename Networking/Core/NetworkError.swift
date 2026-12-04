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
    case serverError(statusCode: Int, body: Data)
    case cancelled
    case noData
    case unknown(Error)
   
    public var errorDescription: String? {
        switch self {
        case .badURL:
            return "Invalid URL"
        case .decodingFailed(let error):
            return "Decoding failed: \(error.localizedDescription)"
        case .serverError(let statusCode, _):
            return "Server error: \(statusCode)"
        case .cancelled:
            return "Request cancelled"
        case .noData:
            return "No data received"
        case .unknown(let error):
            return "Unknown error: \(error.localizedDescription)"
        }
    }
    
    /// Decodes the body of a `.serverError`, e.g. `{"errors":["identity.session.missing_otp"]}`.
    /// Returns `nil` for other cases or when the body does not match `T`.
    public func decodeBody<T: Decodable>(_ type: T.Type, decoder: JSONDecoder = JSONDecoder()) -> T? {
        guard case .serverError(_, let body) = self else { return nil }
        return try? decoder.decode(T.self, from: body)
    }
}
