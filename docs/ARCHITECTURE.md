# A.D.A Clean-Slate Architecture

A.D.A (Autonomous Displayed Agent) is a minimal, zero-polling iOS companion for **Even Realities G1** smart glasses on **stock firmware v1.66**. The Xcode project/target/scheme remain `COGOS` (`com.jackhu.cogos`).

## Layer Diagram

```text
┌──────────────────────────────────────────────────────────┐
│ Layer 3: Debug Harness UI (COGOS/Views/)                 │
│   ConnectView · DisplayHarnessView · PacketLogsView      │
├──────────────────────────────────────────────────────────┤
│ Layer 2: Custom Display Engine (COGOS/Display/)          │
│   G1CanvasRenderer (576×136 1-bpp BMP via ImageRenderer) │
│   G1DisplayController (0x15 BMP, 0x0A, 0x4E, 0x52/0x53)  │
│   DemoCards (CustomHUDCard, PixelAlignmentCard)          │
├──────────────────────────────────────────────────────────┤
│ Layer 1: Zero-Polling G1 Comms (COGOS/G1/)               │
│   G1DeviceSession (state, passive telemetry, EventStream)│
│   G1CommandQueue (actor: serial L→R, ACKs, BMP stream)   │
│   G1Transport (dual-arm CBCentralManager + restoration)  │
│   G1PacketCodec · G1Event · G1Command · G1CRC32          │
└──────────────────────────────────────────────────────────┘
                         ▲
                         │ (Phase 4 Roadmap)
┌──────────────────────────────────────────────────────────┐
│ Layer 4: Multi-Wearable Input & Context (Planned)        │
│   protocol InputSource -> AsyncStream<InputEvent>        │
│   • Apple Watch (WatchConnectivity, Double Tap, Action)  │
│   • AirPods Pro (AVAudioSession mic + on-demand motion)  │
│   • Contextual (sig. location, geofence, EventKit, wear) │
│   • Future: Pebble Index-01 ring (BLE or webhook bridge) │
└──────────────────────────────────────────────────────────┘
```

## Phase 4 Roadmap — Hands-Free Input Architecture

Goal: **never lift a hand to the glasses temple** while keeping both iPhone and glasses battery drain near zero.

### Unified Boundary
```swift
enum InputEvent: Sendable {
    case triggerAsk(source: String)
    case voiceTranscript(String, source: String)
    case navigateNext(source: String)
    case navigatePrevious(source: String)
    case dismiss(source: String)
    case contextChanged(ContextSnapshot)
}

protocol InputSource: AnyObject {
    var id: String { get }
    var events: AsyncStream<InputEvent> { get }
    func start()
    func stop()
}
```

### Planned Adapters

1. **Apple Watch Companion (`watchOS` target + `WatchConnectivity`):**
   - Double Tap (`.handGestureShortcut(.primaryAction)`) for next/confirm/dismiss.
   - Action Button / Siri `AppIntent` to start voice capture on Watch mic (sparing G1 right-arm battery completely).
   - `WCSession.sendMessage` (with `transferUserInfo` fallback) wakes the iPhone app in background and routes `InputEvent` into `G1DisplayController` / future agent backend.
2. **AirPods Pro:**
   - Primary voice route via `AVAudioSession` (`.playAndRecord`, Bluetooth HFP/A2DP) when worn.
   - On-demand `CMHeadphoneMotionManager` nod (confirm/next) and shake (dismiss) detector: **started only while a glasses display surface is active**, immediately stopped on `0x18` clear/dismiss so IMU polling never drains AirPods or iPhone battery.
   - Requires `NSMotionUsageDescription` (already declared in `Info.plist`).
3. **Contextual / Zero-Touch Triggers:**
   - Significant location changes & geofences (replacing continuous GPS).
   - Upcoming EventKit calendar proximity alerts.
   - Glasses wear-state (`F5 06`/`07`/`08`) and head-up (`F5 02`) events from `G1DeviceSession.events`.
4. **Pebble Index-01 Ring (Future Slot):**
   - Fits directly behind `InputSource` via either CoreBluetooth direct capture (UUID `607B5C9B-3700-4E94-F44A-2DF900BCB0C3`, when official Pebble app isn't contending) or the open-source Pebble webhook/MCP bridge.

## Non-Goals (For This Baseline)
- No custom firmware flashing (stock v1.66 only).
- No AI backends, SwiftAgent, SwiftMail, or Glance providers until the comms + display baseline is verified on hardware.
