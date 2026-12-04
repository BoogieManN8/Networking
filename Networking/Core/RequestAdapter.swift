//
//  RequestAdapter.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 04.12.26.
//

import Foundation

/// Changes a request right before it is sent, e.g. to add a CSRF token or sign it.
/// Adapters run in order on the final request (REST and websocket handshake),
/// once per attempt, so a signature can use a fresh nonce every time.
public protocol RequestAdapter: Sendable {
    func adapt(_ request: URLRequest) async throws -> URLRequest
}
