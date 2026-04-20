# ``Networking``

A clean, generic networking layer for Swift using URLSession and modern concurrency.

## Overview

Networking providing a structured approach to building and executing type-safe API requests. This library eliminates repetitive boilerplate by encapsulating paths, methods, and headers behind a flexible `NetworkEndpoint` protocol.

### Key Components

- **NetworkManager**: The central coordinator that executes requests and handles data decoding.
- **NetworkEndpoint**: A protocol used to define your API surface area in a safe, structured way.
- **HTTPMethod**: A type-safe enumeration of standard HTTP methods.
- **NetworkError**: A comprehensive error type covering URL issues, server errors, and decoding failures.

## Topics

### Fundamentals

- ``NetworkManager``
- ``NetworkEndpoint``
- ``HTTPMethod``
- ``NetworkError``