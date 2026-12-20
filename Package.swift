// swift-tools-version:6.2
import PackageDescription

// Minimal native macOS mouse/keyboard MCP server.
// Depends only on the official Swift MCP SDK over stdio; everything else
// is CoreGraphics from the OS. Command Line Tools suffice (no full Xcode).
let package = Package(
    name: "comuse-mcp",
    platforms: [
        .macOS("15.0")
    ],
    dependencies: [
        // Official SDK, 1.0.0 (2026-12-16). Requires Swift 6.2.3+, macOS 15+.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", .upToNextMajor(from: "1.0.0")),
    ],
    targets: [
        // Event construction + validation, separated from the executable so it is testable.
        .target(
            name: "ComuseCore",
            path: "Sources/ComuseCore"),
        .executableTarget(
            name: "comuse-mcp",
            dependencies: [
                "ComuseCore",
                .product(name: "MCP", package: "swift-sdk"),
            ],
            path: "Sources/comuse-mcp"),
        // Automated tests: a plain executable (see Tests/comuse-mcp-tests),
        // because Command Line Tools ship no XCTest/Testing framework.
        .executableTarget(
            name: "comuse-mcp-tests",
            dependencies: ["ComuseCore"],
            path: "Tests/comuse-mcp-tests"),
    ]
)
