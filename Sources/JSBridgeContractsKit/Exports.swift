// The name rules are part of this library's API. They live in a target without dependencies, so the bridge macros
// can use the same implementation: a macro target cannot share a library that depends on swift-syntax with a host
// executable when SwiftPM uses prebuilt swift-syntax (the executable then fails to link).
@_exported import JSBridgeContractsRules
