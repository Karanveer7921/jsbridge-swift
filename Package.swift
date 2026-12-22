// swift-tools-version: 6.2
// Tools version 6.2 is the minimum: it lets Xcode 26 users consume the package and enables
// `.defaultIsolation` and `@concurrent`. Do not use Swift 6.3/6.4-only features in library code.
import CompilerPluginSupport
import PackageDescription

/// The macros' own dependency, listed by every test target that uses the macros, directly or through `JSBridge`.
///
/// Xcode 26 links the macros into those test bundles but leaves out the package targets the macros depend on, so the
/// bundles fail to link ("Undefined symbol: JSBridgeContractsRules…"). Fixed in Swift 6.4 (Xcode 27); remove this when
/// Xcode 26 is no longer supported. Library users are not affected.
/// https://github.com/swiftlang/swift-package-manager/pull/10128
let macroTestSupport: Target.Dependency = "JSBridgeContractsRules"

let package = Package(
    // Package identity comes from the repository URL (`jsbridge-swift`), not from this name.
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
                // The name rules (identifiers, reserved names, duplicate members) shared with the contracts tool.
                "JSBridgeContractsRules",
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]
        ),
        .target(name: "JSBridge", dependencies: ["JSBridgeCore", "JSBridgeWebKit", "JSBridgeMacros"]),
        // The name rules of bridge declarations, used by the macros and the contracts tool. No dependencies: a macro
        // and a host executable cannot share a library that depends on swift-syntax when prebuilts are used.
        .target(name: "JSBridgeContractsRules"),
        .target(
            name: "JSBridgeContractsKit",
            dependencies: [
                "JSBridgeContractsRules",
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftSyntax", package: "swift-syntax"),
            ]
        ),
        .executableTarget(name: "jsbridge-contracts", dependencies: ["JSBridgeContractsKit"]),
        // The Kotlin JVM sample's bridges in Swift, shared by the core tests and the conformance server. Internal to
        // this package: not a product.
        .target(name: "JSBridgeSampleBridges", dependencies: ["JSBridge"]),
        // A stdio server speaking the JVM conformance server's line protocol, for the cross-host differential test.
        // Not a product: `swift run jsbridge-conformance-server` works from a checkout of this package.
        .executableTarget(
            name: "jsbridge-conformance-server",
            dependencies: ["JSBridgeCore", "JSBridgeSampleBridges"]
        ),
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
        .testTarget(
            name: "JSBridgeCoreTests",
            dependencies: ["JSBridgeCore", "JSBridgeSampleBridges", macroTestSupport],
            resources: [.copy("Vectors")]
        ),
        // Feeds the same requests to the Swift and the Kotlin JVM conformance servers and compares the replies
        // (macOS only: it starts both servers as processes).
        .testTarget(
            name: "JSBridgeConformanceTests",
            dependencies: ["JSBridgeCore", "jsbridge-conformance-server", macroTestSupport],
            resources: [.copy("Corpus")]
        ),
        .testTarget(
            name: "JSBridgeMacrosTests",
            dependencies: [
                "JSBridgeMacros",
                macroTestSupport,
                // The generic support reports failures through a handler, so the tests use Swift Testing.
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        ),
        .testTarget(
            name: "JSBridgeContractsTests",
            // JSBridgeCore for the version constants the header must match; the CLI to test it as a process.
            dependencies: ["JSBridgeContractsKit", "JSBridgeCore", "jsbridge-contracts"],
            resources: [.copy("Fixtures")]
        ),
        // Thread placement of generated adapters under both module defaults. The bridges are declared in each test
        // target (the module default applies to the declaring module); the support target holds the shared recorder.
        .target(name: "PlacementTestSupport", dependencies: ["JSBridge"], path: "Tests/PlacementTestSupport"),
        .testTarget(
            name: "JSBridgePlacementMainActorTests",
            dependencies: ["JSBridge", "PlacementTestSupport", macroTestSupport],
            // The settings of Xcode 26 app templates: MainActor by default plus approachable concurrency.
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances"),
            ]
        ),
        .testTarget(
            name: "JSBridgePlacementNonisolatedTests",
            dependencies: ["JSBridge", "PlacementTestSupport", macroTestSupport],
            swiftSettings: [.defaultIsolation(nil)]
        ),
        // Public, open and package bridge types declared in one module and registered from another, so the generated
        // adapters' access level is checked by a real compile.
        .target(name: "AccessLevelTestSupport", dependencies: ["JSBridge"], path: "Tests/AccessLevelTestSupport"),
        .testTarget(
            name: "JSBridgeAccessLevelTests",
            dependencies: ["JSBridge", "AccessLevelTestSupport", macroTestSupport]
        ),
        .testTarget(
            name: "JSBridgeWebKitTests",
            dependencies: ["JSBridge", macroTestSupport],
            resources: [.copy("Web")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
