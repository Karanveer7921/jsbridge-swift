# JSBridge for Swift

A typed RPC bridge between a web app running in a `WKWebView` and native Swift code. JavaScript calls native
methods and reads or writes native properties as promises, and native code pushes events to the page.

It speaks wire protocol **v1**, the same protocol as the Kotlin libraries
([jsbridge-kotlin](https://github.com/Karanveer7921/jsbridge-kotlin)) and the TypeScript `webview-bridge` client, so one web app
works unchanged on Android and iOS. The package is generic: it knows nothing about any particular app.

## Requirements

- iOS / iPadOS 18 or later (macOS 15 and visionOS 2 compile, but only iOS and iPadOS are supported targets)
- Swift 6.2 tools (Xcode 26 or later), Swift 6 language mode

## Installation

Add the package with Swift Package Manager:

```swift
.package(url: "https://github.com/Karanveer7921/jsbridge-swift.git", from: "0.2.1")
```

Then depend on the product you need:

| Product | Contents |
| --- | --- |
| `JSBridge` | Everything: core, WebKit endpoint and macros (use this in an app) |
| `JSBridgeCore` | Codec, runtime and transport, without WebKit |
| `jsbridge-contracts` | Command line tool that generates the TypeScript contract |
| `GenerateBridgeContracts`, `BridgeContractsBuildTool` | SwiftPM plugins around the contracts tool |

The macros use swift-syntax, so the first build compiles it (or uses Xcode's prebuilt copy).

## Quick start

Declare a bridge with the macros:

```swift
import JSBridge

@JSBridge("user")
final class UserBridge: Sendable {
    @JSMethod
    func greet(name: String) -> String { "Hello, \(name) from Swift!" }

    @JSProperty
    let userId: String = "user_102938"
}
```

Register it and connect it to a web view. Create the endpoint before the web view exists, so the page can find
the bridge when it starts:

```swift
let configuration = WKWebViewConfiguration()

let runtime = BridgeRuntime(bridgeName: "NativeBridge")
try runtime.register(UserBridge())

let endpoint = try WebKitEndpoint(
    name: "NativeBridge",
    userContentController: configuration.userContentController,
    origins: [.exact("https://app.example.com")]
)

let webView = WKWebView(frame: .zero, configuration: configuration)
endpoint.attach(to: webView)
let transport = BridgeTransport(endpoint: endpoint, runtime: runtime, disposesEndpoint: true)
```

Origin rules are mandatory and there is no allow-all default. Use `.exact(_:)`, `.subdomains(of:)` or
`.scheme(_:host:)`. Keep a reference to the transport for as long as the web view lives, and call
`transport.dispose()` when you are done. Send an event to the page with `try transport.sendEvent("name")`
(or with a payload).

On the web side, use the `webview-bridge` client:

```ts
const bridge = await buildNativeBridge("NativeBridge");
await bridge.user.greet("Ada");
```

Members of a type marked `@JSRootBridge` are exposed directly on the bridge object instead of in a namespace.

## TypeScript contracts

The `jsbridge-contracts` tool reads your bridge declarations and writes `native-bridge-contracts.d.ts`, the same file
the Kotlin build generates, so the web app is typed against the real native surface. It can run as a command
plugin (`swift package generate-bridge-contracts`) or as a build tool plugin in an Xcode project.

## Versioning

Two numbers exist and they are different things:

- **Wire protocol version** (`BridgeConstants.protocolVersion`, currently `1`). The client compares it by strict
  equality, so it changes only when the wire format breaks.
- **Library version** (`BridgeConstants.libraryVersion`, sent as `bridgeVersion` in the `init` reply, informational
  only). It follows the git tag of this repository, and tags are plain semantic versions without a `v` prefix
  (`0.2.1`). While both hosts are kept in step, the version equals the Kotlin libraries' version.

The API may change between minor versions until 1.0.0.

## Testing

```bash
swift build
swift test
```

The test suite covers the codec, runtime, macros, contracts tool, WebKit endpoint and placement rules. It also
replays a corpus of requests recorded from the Kotlin host to check that both hosts answer identically.

## Contributing

Work happens on feature branches that merge into `develop` through pull requests. `develop` merges into `main` for
releases, again through a pull request.

## License

Apache License 2.0, see [LICENSE](LICENSE).
