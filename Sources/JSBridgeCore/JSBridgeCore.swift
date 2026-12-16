/// Protocol models, JSON values, codec, runtime, transport and errors.
///
/// This module depends on Foundation only, so the same code runs on iOS and on the macOS host.
public enum JSBridgeCore {
    /// The wire protocol version this host speaks.
    public static let protocolVersion = BridgeConstants.protocolVersion
}
