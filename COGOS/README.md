# COGOS — A.D.A iOS Target

This target builds **A.D.A** (Autonomous Displayed Agent), a clean-slate iOS 26+ Swift/SwiftUI companion for **Even Realities G1** smart glasses on **stock firmware v1.66**.

The Xcode project, target, and scheme stay `COGOS` (`com.jackhu.cogos`). The user-facing display name is `A.D.A`.

## Setup

Regenerate `COGOS.xcodeproj` from `project.yml` after adding or removing files:

```bash
xcodegen generate
xcodebuild test -project COGOS.xcodeproj -scheme COGOS -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```

## Live cards

Start on **Home**. The top shows the current mode, battery for each arm and the case, and what is charging. **Input** sets what looking up does, headphone gestures and the card sources. **Output** sets card style, brightness and silent mode, with a deck preview below. **Settings** holds disconnect, head-up angle, wear detection and clear display. **Lab** holds Protocol, Stereo, Surfaces and Logs.

With no permissions the deck shows local time, date and the last G1 battery readings. Use **Refresh preview** without glasses, or **Show on G1** with a worn, connected pair. Opening from the Watch, head-up or **Show glance** Shortcut checks the same sources. No card interrupts you.

- **NYC subway:** enable, allow precise location and refresh near a station. The board shows the nearest stop within 1 km, with up to three upcoming trains per feed direction (N/S), not a recommendation. Use **Pin a station** to keep a specific stop available from your pocket. Unpin with **Use nearest station**. Lookups send coordinates rounded to 0.001° to `api.wheresthefuckingtrain.com`; pinned lookups use station coordinates instead. Station lists are cached for 30 seconds, predictions older than three minutes are rejected and countdowns are recalculated on open.
- **Next calendar event:** allow EventKit full access (required for reading). A.D.A reads the next timed, non-canceled event starting within 24 hours. No calendar content is sent to a server. Outgoing text and bitmap bodies are omitted from the lab log.
- **Local weather:** allow location and refresh. WeatherKit requires a signed iPhone build with WeatherKit enabled for `com.jackhu.cogos` and its provisioning profile. The card includes current temperature, conditions, feels-like temperature and humidity, with Apple Weather attribution on Home. Observations expire after 30 minutes.

Nearby sources use a recent fix or a single foreground location request. There is no continuous GPS or background location permission. A locked iPhone may have no recent fix, so pin a station before using the Watch away from the phone UI. A slow provider can be skipped after a four-second opening budget. No source refresh replaces a card being read.

**Custom monochrome boards** uses the 576×136 layout inside a 640×200 bitmap on each arm. Compare with default native text on hardware, check cancellation mid-transfer and verify both displays clear on timeout, wear loss and head-down. Power saving uses text. The phone preview is an approximation for native text; in bitmap mode it shows the thresholded safe-area image.

## Shared interaction lab

Use Xcode with both iOS and watchOS 26+ SDKs. The iPhone target embeds the `COGOSWatch` companion; signing on hardware also requires provisioning `com.jackhu.cogos.watchkitapp`.

1. Wear a connected G1 and clear other lab surfaces. Open **Lab**, choose **Surfaces**, and load the two samples in Shared interaction lab. Nothing is sent until requested. Samples expire after 10 minutes or on process exit.
2. Press **Show**, run the **Show glance** Shortcut, or use **Show cards** on the Watch. For optional head-up activation, set **When I look up** to **Cards** on Home. This disables the stock dashboard and turns on the app trigger. Restore the previous firmware mode after testing.
3. Switch between phone controls and the Watch app's buttons, Digital Crown or supported Double Tap shortcut. Confirm the same page advances. Leave the Watch app in front for those controls. Default cards use `0x4E 0x71`, so G1 single taps stay firmware-local; double-tap still closes. The Surfaces tap-paged text probe (`0x31`→`0x51`) is the Even AI layout that forwards `F5 01`.
4. Optionally enable **Headphone gestures** before opening a card. With motion permission and compatible headphones, nod and return to neutral for next, or shake to dismiss. No microphone is opened. Verify motion availability with the phone locked separately.
5. Lower your head, remove the glasses, dismiss, or wait for expiry. Verify both lenses clear. For the separate BMP lab, try clearing mid-upload and verify no stale bitmap appears. Clear both waveguides after every hardware test.

## Structure

- `App/` — `COGOSApp`, `AppState`, `ContentView` (Home, Lab and Settings)
- `Glance/` — on-demand sources, snapshots, interruption policy, interaction lifecycle, Watch bridge, headphone gestures and App Intent
- `../Shared/` and `../COGOSWatch/` — navigation commands and paired Watch remote
- `G1/` — zero-polling v1.66 BLE transport, `G1CommandQueue` actor, codecs, CRC-32, `0xF5` events, `G1DeviceSession`
- `Display/` — 576×136 1-bpp BMP renderer (`G1CanvasRenderer`), `G1DisplayController`, demo cards
- `Views/` — `HomeView`, `LabView`, `SettingsView`, `ConnectView`, `StereoLabView`, `DisplayHarnessView`, `PacketLogsView`
- `Supporting/` — `Info.plist`, `COGOS.entitlements`, icons

See [`docs/protocol/`](../docs/protocol/) for the receiver-verified v1.66 protocol reference and [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md) for the Phase 4 hands-free input roadmap.
