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

## Testing

The package includes a comprehensive test suite in the `NetworkingTests` directory. You can run these tests in Xcode using Cmd+U or via the command line.

```bash
swift test
```
