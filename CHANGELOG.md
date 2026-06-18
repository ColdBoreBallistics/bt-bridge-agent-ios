# Changelog

All notable changes to `bt-bridge-agent-ios` are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/) (see [`docs/VERSIONING.md`](docs/VERSIONING.md)).

## [Unreleased]

### Added

- Full iOS implementation of the BT Bridge agent at parity with the Android agent. The
  BTBridgeCore Swift package implements the wire protocol (newline-delimited JSON over TCP),
  BLE central operations via CoreBluetooth (scan, connect, disconnect, service/characteristic
  discovery, read, write, notifications), and the template display runtime. The BTBridgeAgent
  Xcode app provides a SwiftUI interface over TcpClient (Network.framework NWConnection) and
  BleCentral, wired through AgentViewModel. The core logic is covered by 62 unit tests; the
  app builds clean under Swift 6 strict concurrency. On-device verification against real
  hardware (physical BLE peripherals) is a remaining manual step, as CoreBluetooth is not
  available in the iOS Simulator.
