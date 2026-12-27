# COGOS — A.D.A iOS Target

This target builds **A.D.A** (Autonomous Displayed Agent), a clean-slate iOS 26+ Swift/SwiftUI companion for **Even Realities G1** smart glasses on **stock firmware v1.66**.

The Xcode project, target, and scheme stay `COGOS` (`com.jackhu.cogos`). The user-facing display name is `A.D.A`.

## Setup

Regenerate `COGOS.xcodeproj` from `project.yml` after adding or removing files:

```bash
xcodegen generate
xcodebuild test -project COGOS.xcodeproj -scheme COGOS -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```

## Shared interaction lab

Use Xcode with both iOS and watchOS 26+ SDKs. The iPhone target embeds the `COGOSWatch` companion; signing on hardware also requires provisioning `com.jackhu.cogos.watchkitapp`.

1. Wear a connected G1 and clear other lab surfaces. Under **Surfaces → Shared interaction lab**, load the two samples. Nothing is sent until requested. Samples expire after 10 minutes or on process exit.
2. Press **Show**, run the **Show glance** Shortcut, or use **Show cards** on the Watch. For optional head-up activation, select **Suppress** under Protocol to disable the stock dashboard and enable **Show on head-up** in Surfaces. Restore the previous firmware mode after testing.
3. Switch between phone controls, G1 taps, and the Watch app's buttons, Digital Crown or supported Double Tap shortcut. Confirm the same page advances. Leave the Watch app in front for those controls.
4. Optionally enable **Headphone gestures** before opening a card. With motion permission and compatible headphones, nod and return to neutral for next, or shake to dismiss. No microphone is opened. Verify motion availability with the phone locked separately.
5. Lower your head, remove the glasses, dismiss, or wait for expiry. Verify both lenses clear. For the separate BMP lab, try clearing mid-upload and verify no stale bitmap appears. Clear both waveguides after every hardware test.

## Structure

- `App/` — `COGOSApp`, `AppState`, `ContentView` (four-tab harness)
- `Glance/` — source-independent snapshots, interruption policy, interaction lifecycle, Watch bridge, headphone gestures and App Intent
- `../Shared/` and `../COGOSWatch/` — navigation commands and paired Watch remote
- `G1/` — zero-polling v1.66 BLE transport, `G1CommandQueue` actor, codecs, CRC-32, `0xF5` events, `G1DeviceSession`
- `Display/` — 576×136 1-bpp BMP renderer (`G1CanvasRenderer`), `G1DisplayController`, demo cards
- `Views/` — `ConnectView`, `DisplayHarnessView`, `PacketLogsView`
- `Supporting/` — `Info.plist`, `COGOS.entitlements`, icons

See [`docs/protocol/`](../docs/protocol/) for the receiver-verified v1.66 protocol reference and [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md) for the Phase 4 hands-free input roadmap.
