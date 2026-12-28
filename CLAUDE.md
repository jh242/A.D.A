# CLAUDE.md — A.D.A (Autonomous Displayed Agent)

This file describes the clean-slate **A.D.A** codebase for Claude Code. It mirrors [`AGENTS.md`](AGENTS.md) and defers wire-level details to [`docs/protocol/`](docs/protocol/).

## Current State

A.D.A is an **iOS 26+ Swift / SwiftUI** companion app for **Even Realities G1** smart glasses running **stock firmware v1.66**. The Xcode project, target, and scheme stay `COGOS` (`com.jackhu.cogos`). The user-facing name is `A.D.A`.

Legacy AI backends, SwiftAgent, SwiftMail, Glance providers, LC3 audio decoding, and continuous GPS have been removed in favor of a zero-polling BLE comms layer, a custom 576×136 display engine, and Home, Lab and Settings tabs.

## Key Docs

- [`docs/protocol/README.md`](docs/protocol/README.md) — external sources & core invariants
- [`docs/protocol/OPCODES.md`](docs/protocol/OPCODES.md) — complete v1.66 opcode & `0xF5` event catalogue
- [`docs/protocol/DISPLAY_SURFACES.md`](docs/protocol/DISPLAY_SURFACES.md) — `0x15` BMP, `0x06 sub 7` canvas, `0x0A` hybrid card, `0x4E`, `0x52`/`0x53`, `0x54`
- [`docs/protocol/POWER_AND_BLE.md`](docs/protocol/POWER_AND_BLE.md) — battery-drain root causes & zero-polling rules
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — layer architecture & Phase 4 hands-free input roadmap (Apple Watch, AirPods Pro, contextual triggers, future Pebble Index-01)
- [`docs/RELEASING.md`](docs/RELEASING.md) — TestFlight / App Store Connect guide

## Non-Negotiable Rules

- **Dual-arm targeting:** Right (`_R_`) is master, left (`_L_`) is slave (ANCS owner). Write display payloads to BOTH arms.
- **Zero polling & `[0x2C, 0x02]`:** Send `[0x2C, 0x02]` on connect (`ble_proto.c:3242` sets `phone_is_ios = 1`; ANCS alone does NOT). Never add `0x22`, `0x25`, `0x06 0x01`, or battery-polling timers. Only emit 6-byte `0x53` keepalives while a `0x52` live stream is active.
- **iOS ATT MTU & backpressure:** Size `0x15`/`0x4E` chunks from live `maximumWriteValueLength(for: .withoutResponse)` (typically 182 B on iOS) and wait on `canSendWriteWithoutResponse`.
- **No continuous GPS:** Keep `UIBackgroundModes` limited to `bluetooth-central`.
- **BMP CRC includes flash prefix:** `0x16` CRC-32 covers `[0x00, 0x1C, 0x00, 0x00] + bmpData`.
- **No settings writes around a BMP:** the firmware stores no BMP chunks for 5 s after one (`docs/protocol/DISPLAY_SURFACES.md`).
- **`0x4E` truncation:** Always clamp UTF-8 to ≤ 480 bytes on scalar boundaries.
- **Auto brightness:** Always send `[0x01, 0x00, 0x01]` when enabling auto-brightness. Don't resend it after `0x18`.

## Build & Test

```bash
xcodegen generate
xcodebuild test -project COGOS.xcodeproj -scheme COGOS -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```
