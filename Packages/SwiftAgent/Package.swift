// swift-tools-version: 6.2

import CompilerPluginSupport
import PackageDescription

// Vendored from SwiftedMind/SwiftAgent 0.8.0
// (48bfda9219a5014c117aff3294e7987e17218a9d).
//
// Upstream's OpenAISession product also builds SimulatedSession. That target's
// actor initializer (SimulationAdapter.swift) is rejected by a current Xcode
// Release archive: `'nonisolated' on an actor's synchronous initializer is
// invalid`. The app only imports OpenAISession, so this package keeps that
// module and leaves SimulatedSession out of the build.
let package = Package(
  name: "SwiftAgent",
  platforms: [
    .iOS(.v26),
    .macOS(.v26),
  ],
  products: [
    .library(name: "OpenAISession", targets: ["OpenAISession", "SwiftAgent"]),
  ],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-syntax.git", "600.0.0"..<"603.0.0"),
    .package(url: "https://github.com/MacPaw/OpenAI.git", branch: "main"),
    .package(url: "https://github.com/mattt/EventSource", from: "1.2.0"),
  ],
  targets: [
    .macro(
      name: "SwiftAgentMacros",
      dependencies: [
        .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
        .product(name: "SwiftDiagnostics", package: "swift-syntax"),
        .product(name: "SwiftSyntax", package: "swift-syntax"),
        .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
        .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
      ],
    ),
    .target(
      name: "SwiftAgent",
      dependencies: [
        "SwiftAgentMacros",
        "EventSource",
      ],
    ),
    .target(
      name: "OpenAISession",
      dependencies: [
        "SwiftAgent",
        "OpenAI",
        "SwiftAgentMacros",
        "EventSource",
      ],
    ),
  ],
  swiftLanguageModes: [.v6],
)
