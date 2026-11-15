// swift-tools-version: 6.2
// Tools version 6.2 is the minimum: it lets Xcode 26 users consume the package and enables
// `.defaultIsolation` and `@concurrent`. Do not use Swift 6.3/6.4-only features in library code.
import CompilerPluginSupport
import PackageDescription

let package = Package(
    // Package identity comes from the repository URL, not from this name. The final repository name is
    // still open.
    name: "JSBridge",
    platforms: [.iOS(.v18), .macOS(.v15), .visionOS(.v2)],  // only iOS/iPadOS are supported targets
    products: [
        .library(name: "JSBridge", targets: ["JSBridge"]),  // umbrella: core + WebKit + macros
        .library(name: "JSBridgeCore", targets: ["JSBridgeCore"]),  // no WebKit
        // JSBridgeObjC (an optional @objc facade for a Kotlin Multiplatform wrapper) will be added later.
        .executable(name: "jsbridge-contracts", targets: ["jsbridge-contracts"]),
        .plugin(name: "GenerateBridgeContracts", targets: ["GenerateBridgeContracts"]),
        .plugin(name: "BridgeContractsBuildTool", targets: ["BridgeContractsBuildTool"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", "602.0.0"..<"605.0.0")
    ],
    targets: [
        .target(name: "JSBridgeCore", resources: [.copy("PrivacyInfo.xcprivacy")]),
        .target(name: "JSBridgeWebKit", dependencies: ["JSBridgeCore"]),
        .macro(
            name: "JSBridgeMacros",
            dependencies: [
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]
        ),
        .target(name: "JSBridge", dependencies: ["JSBridgeCore", "JSBridgeWebKit", "JSBridgeMacros"]),
        .target(
            name: "JSBridgeContractsKit",
            dependencies: [
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftSyntax", package: "swift-syntax"),
            ]
        ),
        .executableTarget(name: "jsbridge-contracts", dependencies: ["JSBridgeContractsKit"]),
        .plugin(
            name: "GenerateBridgeContracts",
            capability: .command(
                intent: .custom(
                    verb: "generate-bridge-contracts",
                    description: "Generate native-bridge-contracts.d.ts"
                ),
                permissions: [.writeToPackageDirectory(reason: "Writes native-bridge-contracts.d.ts")]
            ),
            dependencies: ["jsbridge-contracts"]
        ),
        .plugin(
            name: "BridgeContractsBuildTool",
            capability: .buildTool(),
            dependencies: ["jsbridge-contracts"]
        ),
        .testTarget(name: "JSBridgeCoreTests", dependencies: ["JSBridgeCore"], resources: [.copy("Vectors")]),
        .testTarget(
            name: "JSBridgeMacrosTests",
            dependencies: [
                "JSBridgeMacros",
                .product(name: "SwiftSyntaxMacrosTestSupport", package: "swift-syntax"),
            ]
        ),
        .testTarget(
            name: "JSBridgeContractsTests",
            dependencies: ["JSBridgeContractsKit"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "JSBridgeWebKitTests", dependencies: ["JSBridge"], resources: [.copy("Web")]),
    ],
    swiftLanguageModes: [.v6]
)
