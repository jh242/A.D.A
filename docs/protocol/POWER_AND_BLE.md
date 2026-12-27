# Power & BLE Battery Analysis (v1.66)

Root causes identified by reading `JohnRThomas/even_realities_decomp` (`1.66_exact`, commit `435c138`) alongside the legacy `COGOS` implementation.

## Why the Legacy Implementation Drained Both Batteries

| # | Legacy Behavior | What `1.66_exact` Actually Does | Battery Impact |
|---|---|---|---|
| 1 | `GlanceService` sent `0x06 0x01` (L+R with ACK) + `0x22 0x05` **every 5 seconds** (720 wake-ups/hr) | `src/threads/threads.c:2992`: `if (conn && !state->phone_is_ios && (now - last_rx_time) > 30000)` disconnects **only non-iOS hosts**. Sending **`[0x2C, 0x02]`** (`ble_proto.c:3238-3245`) sets `phone_is_ios = 1`; ANCS alone does **not** set it, and `[0x2C, 0x01]` falsely sets Android! | Kept both nRF5340 cores, ESB inter-arm sync, and the iPhone BLE radio continuously awake. |
| 2 | Treated `0x06 0x01` as a required clock refresh and `0x22 0x05` as a "commit" | `threads.c:2981` calls `update_dashboard_clock()` internally on the master arm. `0x22` (`BLE_CMD_STATUS`) is just a readback of unread counts/low-power flag. `0x25` is `BLE_CMD_TELEPROMPTER_POSITION_SET`, NOT a heartbeat. | Hundreds of wasted round-trip writes and ACKs per hour. |
| 3 | `NativeLocation` ran continuous `startUpdatingLocation()` with `allowsBackgroundLocationUpdates = true` and `pausesLocationUpdatesAutomatically = false` whenever glasses were connected | Unrelated to firmware — pure iOS app bug. | Prevented iPhone GPS and app process from ever suspending. |
| 4 | Right-arm mic + LC3 streaming (`0x0E 0x01` / `0xF1`) for all voice input | Heavy PDM mic + `liblc3` encoding + continuous BLE notify streaming on the master arm's tiny battery. | Rapid right-arm drain (solved by moving voice capture to AirPods Pro / Apple Watch / Pebble Index-01). |

## iOS CoreBluetooth & Firmware Hardening Rules

1. **One-shot connect handshake (inside `UIApplication.beginBackgroundTask`):** On dual-arm ready (after `didUpdateNotificationStateFor` confirms CCCD notify is active), send:
   - **`[0x2C, 0x02]`** (`BLE_CMD_DEVICE_INFO_GET`, platform = iOS; retry while SMP encryption / `security_pending` clears until `0x2C 0x66` reply arrives on both arms). Without `[0x2C, 0x02]`, `phone_is_ios` stays `0` and the glasses drop after 30 s of idle.
   - `[0x4D, 0xFB]` (MTU / session established)
   - `0x06 0x01` initial time sync (never repeat on a timer; resend only on significant clock/timezone/weather change)
   - `[0x27, 0x01]` wear detection on
   - `[0x01, 0x00, 0x01]` auto-brightness (or user's chosen manual level)
2. **Respect iOS ATT MTU (`185 B` → `182 B` write cap):** CoreBluetooth negotiates ATT MTU 185 (not 498), so `maximumWriteValueLength(for: .withoutResponse)` is typically **182 bytes**. Chunk `0x15` BMP at `min(194, maxLen - 2)` and `0x4E` text at `min(191, maxLen - 9)`. Never hardcode 196/200-byte `.withoutResponse` packets.
3. **True `.withoutResponse` backpressure:** Gate every `.withoutResponse` write on `peripheral.canSendWriteWithoutResponse` and wait for `peripheralIsReady(toSendWriteWithoutResponse:)`. Also note `ble_nus.c:34` drops glasses→phone replies while `security_pending != 0` or `ATT MTU < 100`.
4. **Connection-parameter floor (`ble_ancs.c:84`):** Both arms request `BT_LE_CONN_PARAM_INIT(12, 12, 0, 800)` (15 ms interval, 0 latency). CoreBluetooth exposes no API to slow this down (iOS accepts 15 ms or falls back to 30 ms), which makes zero app polling and zero continuous GPS essential.
5. **State restoration lifecycle:** Instantiate `CBCentralManager` with `CBCentralManagerOptionRestoreIdentifierKey` on a dedicated serial `DispatchQueue` inside `AppDelegate.application(_:didFinishLaunchingWithOptions:)`. In `willRestoreState`, stash peripherals and rebind delegates (match saved UUIDs because restored peripherals may have `name == nil`), and defer `discoverServices`/`connect` until `.poweredOn`. Because `ad[]` omits the NUS UUID, reconnect checks `retrieveConnectedPeripherals(withServices: [uartService])` before `retrievePeripherals(withIdentifiers:)`.
6. **Passive telemetry only & coalescing:** Subscribe to `0xF5` pushes (`F5 0A` glasses battery, `F5 0F` case battery, `F5 09`/`0E` charging, `F5 06`/`07`/`08`/`0B` wear/case, `F5 12` brightness echo). Coalesce duplicate consecutive battery broadcasts in `G1PacketLogStore`. Never poll `0x29` or `0x2C` on timers.
7. **No background timers:** `0x53` keepalive is allowed **exclusively** while an active `0x52` live stream is running on screen, and must stop immediately when the stream ends or clears.
8. **No continuous GPS:** Keep `UIBackgroundModes = ["bluetooth-central"]` only. Future contextual triggers must use `startMonitoringSignificantLocationChanges()` / `CLCircularRegion` geofences.
