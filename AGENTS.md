# AGENTS.md — A.D.A (Autonomous Displayed Agent)

This file describes the clean-slate **A.D.A** codebase for coding agents.

## Current State

A.D.A is an **iOS 26+ Swift / SwiftUI** companion app for **Even Realities G1** smart glasses running **stock firmware v1.66**. The Xcode project, target, and scheme stay `COGOS` (`com.jackhu.cogos`). The display name is `A.D.A`.

Legacy AI backends, SwiftAgent, SwiftMail, Glance providers, LC3 audio decoding, and continuous GPS were wiped so the foundation rests on a verified, zero-polling v1.66 BLE + custom display layer.

## Repository Layout

```text
COGOS/
  App/        COGOSApp, AppState, ContentView (Home, Lab and Settings)
  G1/         G1Identifiers, G1CRC32, G1Command, G1Event, G1PacketCodec,
              G1Transport (dual-arm CBCentralManager + G1CommandQueue actor),
              G1DeviceSession
  Display/    G1CanvasRenderer (576×136 1-bpp BMP), G1DisplayController, DemoCards
  Views/      HomeView, LabView, SettingsView, ConnectView, StereoLabView,
              DisplayHarnessView, PacketLogsView
  Supporting/ Info.plist, COGOS.entitlements, icon-120.png
COGOSTests/   Unit tests for CRC32, packet codec, F5 event parser, BMP renderer
docs/
  protocol/   v1.66 receiver-verified reference (README, OPCODES, DISPLAY_SURFACES, POWER_AND_BLE)
  ARCHITECTURE.md  Clean-slate layers + Phase 4 hands-free input roadmap
  RELEASING.md     TestFlight / App Store Connect upload guide
```

## Key Protocol & Power Rules (Verified Against `even_realities_decomp` `1.66_exact`)

1. **Right arm (`_R_`) is master, left arm (`_L_`) is slave.** Left arm connects with `CBConnectPeripheralOptionRequiresANCS: true`.
2. **Write display payloads to BOTH arms.** ESB inter-leg sync carries state/indices only, not display content (`0x06`, `0x0A`, `0x15`, `0x1E`, `0x4E`, `0x52`, `0x54`).
3. **Zero polling / declare iOS via `[0x2C, 0x02]`.** `ble_proto.c:3242` sets `phone_is_ios = 1` **only** when `[0x2C, 0x02]` is sent (ANCS alone does NOT set it, and `[0x2C, 0x01]` sets Android!). Once set, `threads.c:2992` skips the 30 s idle disconnect. Do NOT add `0x22` / `0x25` / `0x06 0x01` timers. Only `0x52` live streaming emits `0x53` keepalives, and only while streaming.
4. **Respect iOS ATT MTU & backpressure.** Chunk `0x15` and `0x4E` using live `maximumWriteValueLength(for: .withoutResponse)` (typically 182 B on iOS, NOT 196/200 B) and gate writes on `canSendWriteWithoutResponse` / `peripheralIsReady`.
5. **No continuous GPS.** `UIBackgroundModes` contains `bluetooth-central` only.
5. **BMP upload (`0x15`/`0x20`/`0x16`):** 576×136 1-bpp bottom-up Windows BMP (9854 bytes). Prepend 4-byte BE flash address `0x001C0000` on chunk 0, and include those 4 bytes in the IEEE 802.3 CRC-32 sent in `0x16`. Uploads fail for 5 s after any settings write, so go through `G1CommandQueue.sendStereoBMP`, which waits, checks and retries (`docs/protocol/DISPLAY_SURFACES.md`).
6. **`0x4E` 480-byte buffer cap:** Firmware performs NO bounds check; always truncate UTF-8 at ≤ 480 bytes on scalar boundaries (`G1PacketCodec.textSetPackets`).
7. **Auto-brightness floor:** Manual brightness clamps auto from below; send `0x01 0x00 0x01` for full-range auto brightness. Don't resend it after `0x18`; the firmware restores it, and the write blocks BMP uploads for 5 s.

## Building & Testing

Regenerate `COGOS.xcodeproj` from `project.yml` after adding/removing files:

```bash
xcodegen generate
xcodebuild test -project COGOS.xcodeproj -scheme COGOS -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```
