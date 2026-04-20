// swift-tools-version: 6.0
//
//  Package.swift
//  Networking
//
//  Created by Tengiz Kiknadze on 21.04.26.
//  Description: A clean, generic networking layer for Swift using URLSession and async/await.
//

import PackageDescription

let package = Package(
    name: "Networking",
    platforms: [
        .iOS(.v14),
        .macOS(.v11),
        .tvOS(.v14),
        .watchOS(.v7)
    ],
    products: [
        .library(name: "Networking", targets: ["Networking"]),
    ],
    targets: [
        .target(
            name: "Networking",
            path: "Networking"
        ),
        .testTarget(
            name: "NetworkingTests",
            dependencies: ["Networking"],
            path: "NetworkingTests"
        )
    ]
)
