# Changelog

All notable changes to `bt-bridge-agent-ios` are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/) (see [`docs/VERSIONING.md`](docs/VERSIONING.md)).

## [Unreleased]

## [0.9.0] — 2026-06-18

First versioned release. Implements the iOS BT Bridge agent at parity with the Android agent.

### Added

- The agent connects to the BT Bridge broker over TCP and executes BLE operations on demand:
  scan, connect, disconnect, service/characteristic discovery, read, write, and notification
  subscriptions, speaking the BT Bridge wire protocol (newline-delimited JSON).
- Template display runtime: the agent renders incoming BLE data using display templates pushed
  from the broker, with a raw hex-dump fallback when no template matches.
- A SwiftUI interface for entering the broker address, scanning and connecting to devices,
  viewing rendered device data, and answering broker test prompts.

### Notes

- The core logic is covered by 62 unit tests and the app builds under Swift 6 strict concurrency.
  On-device verification against real BLE hardware is a remaining manual step, as CoreBluetooth
  is not available in the iOS Simulator.
