import Testing
@testable import JSBridgeCore

@Suite struct JSBridgeCoreTestsPlaceholder {
    @Test func protocolVersionIsOne() { #expect(JSBridgeCore.protocolVersion == 1) }
}
