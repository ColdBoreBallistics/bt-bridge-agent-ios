# Contributing to bt-bridge-agent-ios

Thanks for your interest in contributing. This is the iOS agent for the BT Bridge BLE
hardware-test harness — the functional equivalent of
[`bt-bridge-agent-android`](https://github.com/ColdBoreBallistics/bt-bridge-agent-android),
speaking the same wire protocol to [`bt-bridge-broker`](https://github.com/ColdBoreBallistics/bt-bridge-broker).

> **Status: not yet implemented.** The repository carries its governance, CI, and documentation
> scaffolding so that implementation can begin cleanly. Until code lands, the most valuable
> contributions are to the design/protocol documentation (`README.md`) and the build/CI setup.

## 1. Project layout (once implemented)

The app will be a SwiftUI application using Core Bluetooth for BLE and `Network.framework`
(`NWConnection`) for the outbound TCP connection to the broker. Expected high-level structure:

```
BTBridge.xcodeproj / Package.swift
Sources/
  BTBridgeApp.swift        app entry
  BleManager.swift         Core Bluetooth operations
  TcpClient.swift          broker TCP connection (NWConnection)
  Protocol.swift           command parsing + event builders (wire format)
  Template/                template runtime (renderer, store, GATT analyser)
  UI/                      SwiftUI views
Tests/                     XCTest unit tests
```

## 2. Development setup

Requires **Xcode** (current release) on macOS. Build with the standard Xcode toolchain —
`xcodebuild` on the command line for CI parity.

```bash
git clone git@github.com:ColdBoreBallistics/bt-bridge-agent-ios.git
cd bt-bridge-agent-ios
# once an Xcode project / Swift package exists:
xcodebuild -scheme BTBridge -destination 'platform=iOS Simulator,name=iPhone 15' build test
```

## 3. The wire protocol

The protocol is identical to the Android agent and is owned by the broker.
See [`PROTOCOL.md`](https://github.com/ColdBoreBallistics/bt-bridge-broker/blob/main/PROTOCOL.md)
in `bt-bridge-broker` — that is the authoritative specification. Do not diverge from it; a protocol
change is proposed and made there first, then implemented here.

## 4. Code style

- Follow standard Swift API design guidelines and `swift-format` / SwiftLint defaults.
- Keep BLE and protocol logic testable (XCTest); avoid putting wire-format logic in views.
- No unguarded debug output in release builds — gate diagnostics behind `#if DEBUG`.

## 5. Commit and PR conventions

- Conventional Commits: `type(scope): description` (`feat`/`fix`/`chore`/`docs`/`refactor`/`test`/`ci`/`build`).
- Branch per change off `main` (`feat/...`, `fix/...`); squash-merge via reviewed PR.
- `main` is always releasable and is branch-protected (CI must pass; one approving review).

## 6. Templates are a separate repo

Device/display templates live in
[`bt-bridge-templates`](https://github.com/ColdBoreBallistics/bt-bridge-templates), not here.

## 7. Versioning & releases

This project follows [Semantic Versioning](https://semver.org/); see [`docs/VERSIONING.md`](docs/VERSIONING.md)
for the bump rules, tag format (`v<version>`), and release flow. User-facing changes go in
[`CHANGELOG.md`](CHANGELOG.md) (Keep a Changelog format) under `Unreleased`. To report a security
issue, see [`SECURITY.md`](SECURITY.md) — do not open a public issue.

## 8. Code of Conduct & licensing

By contributing you agree your contribution is licensed under [Apache-2.0](LICENSE) and that you
will abide by our [Code of Conduct](CODE_OF_CONDUCT.md).
