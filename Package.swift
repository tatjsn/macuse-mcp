// swift-tools-version:6.2
import PackageDescription

// Minimal native macOS mouse/keyboard MCP server.
// Depends only on the official Swift MCP SDK over stdio; everything else
// is CoreGraphics from the OS. Command Line Tools suffice (no full Xcode).
let package = Package(
    name: "macuse-mcp",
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
            name: "MacuseCore",
            path: "Sources/MacuseCore"),
        .executableTarget(
            name: "macuse-mcp",
            dependencies: [
                "MacuseCore",
                .product(name: "MCP", package: "swift-sdk"),
            ],
            path: "Sources/macuse-mcp"),
        // Automated tests: a plain executable (see Tests/macuse-mcp-tests),
        // because Command Line Tools ship no XCTest/Testing framework.
        .executableTarget(
            name: "macuse-mcp-tests",
            dependencies: ["MacuseCore"],
            path: "Tests/macuse-mcp-tests"),
    ]
)
