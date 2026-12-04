//
//  BinanceWebSocketTests.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//

import XCTest
@testable import Networking

final class BinanceWebSocketTests: XCTestCase {
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NETWORKING_LIVE_TESTS"] == "1", "Live network test, set NETWORKING_LIVE_TESTS=1")
    }
    
    // MARK: - Binance Models
    
    struct BinanceKlineResponse: Codable {
        let eventType: String
        let eventTime: Int64
        let symbol: String
        let kline: BinanceKlineData
        
        enum CodingKeys: String, CodingKey {
            case eventType = "e"
            case eventTime = "E"
            case symbol = "s"
            case kline = "k"
        }
    }
    
    struct BinanceKlineData: Codable {
        let startTime: Int64
        let closeTime: Int64
        let symbol: String
        let interval: String
        let firstTradeId: Int64
        let lastTradeId: Int64
        let openPrice: String
        let closePrice: String
        let highPrice: String
        let lowPrice: String
        let baseAssetVolume: String
        let numberOfTrades: Int
        let isClosed: Bool
        let quoteAssetVolume: String
        
        enum CodingKeys: String, CodingKey {
            case startTime = "t"
            case closeTime = "T"
            case symbol = "s"
            case interval = "i"
            case firstTradeId = "f"
            case lastTradeId = "L"
            case openPrice = "o"
            case closePrice = "c"
            case highPrice = "h"
            case lowPrice = "l"
            case baseAssetVolume = "v"
            case numberOfTrades = "n"
            case isClosed = "x"
            case quoteAssetVolume = "q"
        }
        
        // Helper properties to match the user's expected float behavior
        var open: Double { Double(openPrice) ?? 0 }
        var close: Double { Double(closePrice) ?? 0 }
        var high: Double { Double(highPrice) ?? 0 }
        var low: Double { Double(lowPrice) ?? 0 }
        var volume: Double { Double(baseAssetVolume) ?? 0 }
        var timeInSeconds: Double { Double(startTime) / 1000.0 }
    }
    
    // MARK: - Binance Endpoint
    
    struct BinanceKlineEndpoint: WebSocketEndpoint {
        let symbol: String
        let interval: String
        let isFutures: Bool
        
        var path: String {
            "\(symbol.lowercased())@kline_\(interval)"
        }
        
        var pingInterval: TimeInterval? { 20.0 }
        
        var reconnectPolicy: WebSocketReconnectPolicy {
            WebSocketReconnectPolicy(maxAttempts: 5, baseDelay: 2.0, maxDelay: 60.0)
        }
    }
    
    // MARK: - Tests
    
    func testBinanceSpotKlineStream() async throws {
        let baseURL = URL(string: "wss://stream.binance.com:9443/ws")!
        let manager = NetworkManager(baseURL: baseURL, logger: LogManager(subsystem: "BinanceTest"))
        
        let endpoint = BinanceKlineEndpoint(symbol: "btcusdt", interval: "1m", isFutures: false)
        let connection = manager.webSocket(endpoint: endpoint)
        
        let expectation = expectation(description: "Receive at least one kline update")
        
        // Connect and listen
        let stream = await connection.connect()
        
        let task = Task {
            do {
                for try await message in stream {
                    let response = try message.decode(BinanceKlineResponse.self)
                    let k = response.kline
                    
                    let status = k.isClosed ? "CLOSED" : "LIVE"
                    let date = Date(timeIntervalSince1970: k.timeInSeconds)
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    let ts = formatter.string(from: date)
                    
                    print("[\(ts)] \(status) \(response.symbol.uppercased()) \(k.interval) → " +
                          "O:\(String(format: "%.8f", k.open)) " +
                          "H:\(String(format: "%.8f", k.high)) " +
                          "L:\(String(format: "%.8f", k.low)) " +
                          "C:\(String(format: "%.8f", k.close)) " +
                          "V:\(String(format: "%.8f", k.volume))")
                    
                    XCTAssertEqual(response.symbol.lowercased(), "btcusdt")
                    XCTAssertGreaterThan(k.open, 0)
                    
                    expectation.fulfill()
                    break // We only need one for the test
                }
            } catch {
                XCTFail("Stream failed with error: \(error)")
            }
        }
        
        await fulfillment(of: [expectation], timeout: 15.0)
        await connection.disconnect()
        task.cancel()
    }
    
    func testBinanceFuturesKlineStream() async throws {
        // Binance Futures use a different base URL
        let baseURL = URL(string: "wss://fstream.binance.com/ws")!
        let manager = NetworkManager(baseURL: baseURL, logger: LogManager(subsystem: "BinanceFuturesTest"))
        
        let endpoint = BinanceKlineEndpoint(symbol: "ethusdt", interval: "1m", isFutures: true)
        let connection = manager.webSocket(endpoint: endpoint)
        
        let expectation = expectation(description: "Receive at least one futures kline update")
        
        let stream = await connection.connect()
        
        let task = Task {
            do {
                for try await message in stream {
                    let response = try message.decode(BinanceKlineResponse.self)
                    let k = response.kline
                    
                    let status = k.isClosed ? "CLOSED" : "LIVE"
                    let date = Date(timeIntervalSince1970: k.timeInSeconds)
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    let ts = formatter.string(from: date)
                    
                    print("[\(ts)] \(status) (FUTURES) \(response.symbol.uppercased()) \(k.interval) → " +
                          "O:\(String(format: "%.8f", k.open)) " +
                          "H:\(String(format: "%.8f", k.high)) " +
                          "L:\(String(format: "%.8f", k.low)) " +
                          "C:\(String(format: "%.8f", k.close)) " +
                          "V:\(String(format: "%.8f", k.volume))")
                    
                    XCTAssertEqual(response.symbol.lowercased(), "ethusdt")
                    expectation.fulfill()
                    break
                }
            } catch {
                XCTFail("Stream failed with error: \(error)")
            }
        }
        
        await fulfillment(of: [expectation], timeout: 15.0)
        await connection.disconnect()
        task.cancel()
    }
}
