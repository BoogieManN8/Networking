# Networking

A lightweight, generic networking layer for Swift built on top of URLSession. This package provides a clean way to define endpoints and execute type-safe network requests using modern async/await syntax.

## Features

- **Generic & Type-Safe**: Leverages Swift's Generics and Codable for seamless request/response handling.
- **Endpoint Protocol**: Define your API surface using a structured protocol that encapsulates paths, methods, headers, and query items.
- **Modern Concurrency**: Uses async/await for predictable and readable network code.
- **Zero Dependencies**: Built entirely on standard Foundation components.
- **Resilient Decoding**: Includes a custom date decoding strategy to handle common ISO8601 and fallback date formats.

## Usage

### 1. Define an Endpoint

Create an enum or struct conforming to the `NetworkEndpoint` protocol.

```swift
import Foundation
import Networking

enum MyAPI: NetworkEndpoint {
    case getUsers
    case createUser(name: String, email: String)
    
    var path: String {
        switch self {
        case .getUsers: return "users"
        case .createUser: return "users"
        }
    }
    
    var method: HTTPMethod {
        switch self {
        case .getUsers: return .get
        case .createUser: return .post
        }
    }
    
    var body: Encodable? {
        switch self {
        case .createUser(let name, let email):
            return ["name": name, "email": email]
        default:
            return nil
        }
    }
}
```

### 2. Initialize NetworkManager

```swift
let baseURL = URL(string: "https://api.example.com")!
let network = NetworkManager(baseURL: baseURL)
```

### 3. Make Requests

#### Fetch and Decode
```swift
let users: [User] = try await network.request(MyAPI.getUsers)
```

#### Fire and Forget
```swift
try await network.request(MyAPI.createUser(name: "John", email: "john@example.com"))
```

#### Raw Data or Assets
```swift
let data = try await network.requestRaw(MyAPI.getUsers)
```

#### Headers

Every request sends `Accept: application/json`, and `Content-Type: application/json` when it has a body. Headers set by the endpoint win over these defaults.

#### Request Adapters

Adapters change the final request right before it is sent, in the order given. They also run on the websocket handshake, and again on every reconnect.

```swift
struct CSRFAdapter: RequestAdapter {
    let token: @Sendable () async -> String?

    func adapt(_ request: URLRequest) async throws -> URLRequest {
        var request = request
        if let token = await token() {
            request.setValue(token, forHTTPHeaderField: "X-CSRF-Token")
        }
        return request
    }
}

let network = NetworkManager(baseURL: baseURL, adapters: [CSRFAdapter(token: { await session.csrfToken })])
```

You can also pass your own `decoder:` and `encoder:`. The default decoder reads ISO 8601 dates with or without fractional seconds.

#### Errors

A non-2xx response throws `NetworkError.serverError(statusCode:body:)`. Decode the body to read the server's error codes:

```swift
struct APIErrors: Decodable { let errors: [String] }

do {
    try await network.request(MyAPI.createUser(name: "John", email: "john@example.com"))
} catch let error as NetworkError {
    if let codes = error.decodeBody(APIErrors.self)?.errors {
        print(codes) // ["identity.session.missing_otp"]
    }
}
```

A cancelled request throws `NetworkError.cancelled`. A response that does not match the type throws `NetworkError.decodingFailed`.

### 4. WebSocket Connections

The package provides a robust, actor-isolated WebSocket connection manager with automatic reconnection and keep-alive support.

#### Define a WebSocket Endpoint
```swift
struct MarketFeed: WebSocketEndpoint {
    var path: String { "v1/market/feed" }
    var pingInterval: TimeInterval? { 30.0 }
}
```

#### Connect and Receive Messages
```swift
let connection = network.webSocket(endpoint: MarketFeed())

Task {
    for try await message in await connection.connect() {
        if case .text(let text) = message {
            print("Received: \(text)")
        }
    }
}
```

#### Send Messages
```swift
try await connection.send(text: "subscribe:AAPL")
// or send Encodable objects
try await connection.send(MyMessage(action: "unsubscribe"))
```

#### Subscriptions

Subscriptions are sent as soon as the connection is open, and sent again after every reconnect.

```swift
await connection.subscribe(.text(#"{"event":"subscribe","streams":["btcusdt.trades"]}"#))
// Stop re-sending it (sends nothing; send your own unsubscribe message)
await connection.removeSubscription(.text(#"{"event":"subscribe","streams":["btcusdt.trades"]}"#))
```

#### Reconnects and Keep-Alive

- The connection pings every `pingInterval` seconds. A failed or late pong reconnects.
- Reconnect delays grow exponentially with random jitter, up to `reconnectPolicy.maxAttempts`. The counter resets after each successful connect.
- `disconnect()` stops reconnecting and finishes the message stream. `connect()` and `disconnect()` are safe to call repeatedly, e.g. when the app goes to the background and back.
- Each `connect()` returns a new stream and finishes the previous one, so read from the stream it returns. Subscriptions are kept across `disconnect()`.

## Testing

The package includes a comprehensive test suite in the `NetworkingTests` directory. You can run these tests in Xcode using Cmd+U or via the command line.

```bash
swift test
```

Tests run offline. Tests that hit real servers are skipped unless you set `NETWORKING_LIVE_TESTS=1`.
