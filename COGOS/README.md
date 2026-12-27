# COGOS — A.D.A iOS Target

This target builds **A.D.A** (Autonomous Displayed Agent), a clean-slate iOS 26+ Swift/SwiftUI companion for **Even Realities G1** smart glasses on **stock firmware v1.66**.

The Xcode project, target, and scheme stay `COGOS` (`com.jackhu.cogos`). The user-facing display name is `A.D.A`.

## Setup

Regenerate `COGOS.xcodeproj` from `project.yml` after adding or removing files:

```bash
xcodegen generate
xcodebuild test -project COGOS.xcodeproj -scheme COGOS -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```

## Structure

- `App/` — `COGOSApp`, `AppState`, `ContentView` (3-tab harness)
- `G1/` — zero-polling v1.66 BLE transport, `G1CommandQueue` actor, codecs, CRC-32, `0xF5` events, `G1DeviceSession`
- `Display/` — 576×136 1-bpp BMP renderer (`G1CanvasRenderer`), `G1DisplayController`, demo cards
- `Views/` — `ConnectView`, `DisplayHarnessView`, `PacketLogsView`
- `Supporting/` — `Info.plist`, `COGOS.entitlements`, icons

See [`docs/protocol/`](../docs/protocol/) for the receiver-verified v1.66 protocol reference and [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md) for the Phase 4 hands-free input roadmap.
