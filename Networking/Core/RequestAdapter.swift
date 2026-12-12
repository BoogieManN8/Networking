//
//  RequestAdapter.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 04.12.26.
//

import Foundation

public protocol RequestAdapter: Sendable {
    func adapt(_ request: URLRequest) async throws -> URLRequest
}
