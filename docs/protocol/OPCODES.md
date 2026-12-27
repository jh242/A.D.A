# v1.66 Opcode & Event Catalogue

Synthesized from `src/ble/ble_cmd.h` and `report_event_to_phone` call sites in `JohnRThomas/even_realities_decomp` (`1.66_exact`, commit `435c138`), reconciled with `Cheddies1/even-g1-companion`.

`ble_process_req_dispatch` routes byte 0 by range:
- `0x01`–`0x27`: **PUT** (`ble_process_put_req`)
- `0x29`–`0x3F`: **GET** (`ble_process_get_req`)
- `0x47`–`0x56`: **POST** (`ble_process_post_req`)
- `0xF1`, `0xF4`, `0xF5`: **Report** (glasses → phone)
- `0x23` (`'#'`) is NOT a command opcode; it prefixes ASCII debug hooks (e.g., `"#l0"` sets `BLE_DEBUG = 1` to stream `0xF4` logs, `"#l1"` disables; `ble_proto.c:4907-4914`).

## PUT Opcodes (`0x01`–`0x27`)

| Opcode | Name (`ble_cmd.h`) | Purpose / Notes |
|---|---|---|
| `0x01` | `BLE_CMD_BRIGHTNESS_SET` | `[0x01, level(0..42), auto(0/1)]`. Manual level is a floor under auto; send `0x01 0x00 0x01` for full auto range. |
| `0x02` | `BLE_CMD_ANTI_SHAKE_SET` | 3-DOF anti-shake enable. |
| `0x03` | `BLE_CMD_SILENT_MODE_SET` | `[0x03, mode, suppressBitmap]`: `0x0C` (12) = silent/DND on (parks IMU loop at 1 Hz); `0x0A` (10) = normal (`suppressBitmap = 0x01` skips the "Silent mode off" popup). |
| `0x04` | `BLE_CMD_NOTIFI_WHITELIST_SET` | JSON ANCS notification app allowlist (`whitelist.c:117-132`: third-party bundle IDs NOT in `list[]` are blocked by firmware — keep `com.jackhu.cogos` omitted so APNs wakes A.D.A without duplicate stock ANCS popups). |
| `0x05` | `BLE_CMD_DEBUG_CONTROL` | Debug simulation / log level / dashboard mode. |
| `0x06` | `BLE_CMD_DASHBOARD_SET` | Dashboard data (see `enum ble_dashboard_sub`). |
| `0x07` | `BLE_CMD_COUNTDOWN_TIMER` | Countdown timer (digits render garbled on v1.66). |
| `0x08` | `BLE_CMD_HEAD_UP_ACTION_SET` | `[0x08, 0x06, 0x00, seq, 0x03, mode]` to both arms (`ble_proto.c:360-390`, `FINDINGS-settings.md`): `0x00` = stock dashboard on head-up, `0x02` = none (disables stock head-up popup while `imu_fusion.c:393` still emits `F5 02`/`03` over BLE!). Sub `0x04` reads back current startup mode. |
| `0x09` | `BLE_CMD_TELEPROMPTER_INFO` | Teleprompter text payload. |
| `0x0A` | `BLE_CMD_NAVIGATION_INFO` | Structured hybrid navigation card (see `DISPLAY_SURFACES.md`). Sub `0x00` echoes 6-byte `[0x0A, 0x06, 0x00, seq, 0x00, 0x00]` OK (`0x01` error). |
| `0x0B` | `BLE_CMD_HEAD_UP_ANGLE_SET` | `[0x0B, degrees, 0x01]`. |
| `0x0D` | `BLE_CMD_TRANSLATE_SRC_TEXT` | Translate source text. |
| `0x0E` | `BLE_CMD_MICROPHONE_SET` | `[0x0E, 0x01/0x00]` enable/disable right-arm mic. |
| `0x0F` | `BLE_CMD_TRANSLATE_DST_TEXT` | Translate destination text. |
| `0x10` | `BLE_CMD_HEAD_UP_CALIBRATION` | Pitch calibration. |
| `0x14` | `BLE_CMD_NOTIFY_EN` | Enable/disable ANCS notifications. |
| `0x15` | `BLE_CMD_FILE_UPLOAD` | Raw file/BMP upload chunk (prepended BE flash addr on chunk 0). |
| `0x16` | `BLE_CMD_BITMAP_SHOW` | `[0x16, crcBE3..crcBE0]` — CRC-32 verify + show uploaded BMP. |
| `0x17` | `BLE_CMD_UPGRADE_CONTROL` | Erase DFU flash (do not send in normal operation). |
| `0x18` | `BLE_CMD_BITMAP_HIDE` | Close/exit active display surface (BMP, text, etc.). |
| `0x1C` | `BLE_CMD_TRANSLATE_CONTROL` | Translate language / start / pause. |
| `0x1E` | `BLE_CMD_QUICK_NOTE_CONTROL` | Dashboard quick-note slots (sub `0x03` replaces/deletes slots). |
| `0x1F` | `BLE_CMD_TUTORIAL_CONTROL` | Onboarding tutorial control. |
| `0x20` | `BLE_CMD_FILE_UPLOAD_COMPLETE` | `[0x20, 0x0D, 0x0E]` — finalize upload stream. |
| `0x22` | `BLE_CMD_STATUS` | `[0x22, 0x05, 0x00, seq, 0x01]` — status readback (`unread_msg_num`, `notes_index+1`, `low_power`). **NOT** a dashboard commit. |
| `0x24` | `BLE_CMD_TELEPROMPTER_SUSPEND` | Pause/resume teleprompter. |
| `0x25` | `BLE_CMD_TELEPROMPTER_POSITION_SET` | Sub 4 = teleprompter app sync. **NOT** a general BLE heartbeat. |
| `0x26` | `BLE_CMD_HARDWARE_SET` | Hardware settings (see `enum ble_hw_sub`). |
| `0x27` | `BLE_CMD_WEAR_DETECTION_SET` | `[0x27, 0x01/0x00]` wear-detection enable. |

### `0x06` Dashboard Sub-Commands (`data[4]`)

| Value | Name | Meaning |
|---|---|---|
| `0x01` | `DASHBOARD_SUB_TIME_WEATHER` | Fixed 22-byte time + weather packet. |
| `0x02` | `DASHBOARD_SUB_WEATHER` | Weather update only. |
| `0x03` | `DASHBOARD_SUB_PANE_CALENDAR` | Calendar pane TLV chunks. |
| `0x04` | `DASHBOARD_SUB_PANE_STOCK` | Stock pane data. |
| `0x05` | `DASHBOARD_SUB_PANE_NEWS` | News pane data. |
| `0x06` | `DASHBOARD_SUB_PANE_MODE` | Fixed 7-byte dashboard mode + secondary pane. |
| `0x07` | `DASHBOARD_SUB_PANE_CANVAS` | Custom bitmap canvas (`citywalk`/map). |

### `0x26` Hardware Sub-Commands (`data[4]`)

| Value | Name | Meaning |
|---|---|---|
| `0x01` | `HW_SUB_USER_DATA_RESET` | Reset user data (destructive). |
| `0x02` | `HW_SUB_HEIGHT_DEPTH` | `[0x26, 0x08, 0x00, seq, 0x02, previewOpen(0/1), heightGear(0..8), distanceGear(1..9)]` (`ble_proto.c:2934`, `ble_req.c:231`, `ui_raster_height.c:16`). |
| `0x03` | `HW_SUB_GIVE_MIC_TRANSM_SEM` | Signal mic transmission semaphore. |
| `0x04` | `HW_SUB_LUM_GEAR` | Luminance gear. |
| `0x05` | `HW_SUB_DOUBLE_TAP_ACTION` | Persisted double-tap action binding. |
| `0x06` | `HW_SUB_LUM_COEFFICIENT` | Calibration luminance coefficient. |
| `0x07` | `HW_SUB_LONG_PRESS_ENABLE` | Long-press enable flag. |
| `0x08` | `HW_SUB_MIC_ON_HEAD_UP` | `[0x26, 0x06, 0x00, seq, 0x08, 0x01]` disables firmware auto-start of the right-arm mic when the stock dashboard opens on head-up (`data[5] == 1` sets `head_up_mic_disabled`; any other value clears it). ACK `[0x26, 0x06, 0x00, seq, 0x08, 0xC9]` (`ble_proto.c:3010-3015`, `:2920-3024`). Flag is RAM-only and defaults to enabled; resend on every connect. Read back with `0x3F 0x08`. |

## GET Opcodes (`0x29`–`0x3F`)

| Opcode | Name | Notes |
|---|---|---|
| `0x29` | `BLE_CMD_BRIGHTNESS_GET` | Returns `[0x29, 0x65, level, auto, ...]`. |
| `0x2A` | `BLE_CMD_ANTI_SHAKE_GET` | Read anti-shake flag. |
| `0x2B` | `BLE_CMD_SILENT_MODE_GET` | Returns `[0x2B, 0x69, displayMode(0x0A/0x0C), wearEvent, ...]`. |
| `0x2C` | `BLE_CMD_DEVICE_INFO_GET` | `[0x2C, 0x02]` = **iOS** (`phone_is_ios = 1`, disables 30 s idle disconnect), `[0x2C, 0x01]` = Android (`phone_is_ios = 0`). Replies `[0x2C, 0x66, battL, battR, volt, curr, temp, mVer0..2, sVer0..2, ...]`. |
| `0x2D` | `BLE_CMD_MAC_GET` | Master/node/slave MAC addresses. |
| `0x2E` | `BLE_CMD_NOTIFI_WHITELIST_GET` | Read notification whitelist. |
| `0x32` | `BLE_CMD_HEAD_UP_ANGLE_GET` | Returns `[0x32, 0x6D, angleDegrees, wearFlag, ...]`. |
| `0x33` | `BLE_CMD_GLASSES_SN_GET` | Lens serial number. |
| `0x34` | `BLE_CMD_DEVICE_SN_GET` | Glasses serial number. |
| `0x35` | `BLE_CMD_ESB_CHANNEL_GET` | ESB radio channel. |
| `0x36` | `BLE_CMD_NOTIF_COUNT_GET` | Stored notification count. |
| `0x37` | `BLE_CMD_TIME_SINCE_BOOT_GET` | Uptime. |
| `0x38` | `BLE_CMD_ANCS_ENABLE_GET` | ANCS enable state. |
| `0x39` | `BLE_CMD_RUNNING_APP_GET` | `[0x39, 0x05, 0x00, seq, 0x00]` → replies `[0x39, 0x05, 0x00, seq, 0x00, screenID]` (`0xFF` on length error; `ble_proto.c:3350`). |
| `0x3A` | `BLE_CMD_WEAR_DETECTION_GET` | Wear detection enabled flag. |
| `0x3B` | `BLE_CMD_RASTER_CONFIG_GET` | Returns `[0x3B, 0xC9, heightGear(0..8), distanceGear(1..9), ...]` (`ble_proto.c:3373`). |
| `0x3C` | `BLE_CMD_NOTIF_AUTO_DISPLAY_GET` | Auto-display notification flag. |
| `0x3D` | `BLE_CMD_LANGUAGE_SET` | Language setting (placed in GET range). |
| `0x3E` | `BLE_CMD_BURIAL_POINT_GET` | Telemetry/diagnostics dump. |
| `0x3F` | `BLE_CMD_HARDWARE_GET` | `[0x3F, sub]` reads back `enum ble_hw_sub` 5..8. Reply `[0x3F, sub, 0xC9, value]`. Sub `0x08` returns `head_up_mic_disabled` (`0` = mic on, `1` = off) (`ble_proto.c:3426-3446`). |

## POST Opcodes (`0x47`–`0x56`)

| Opcode | Name | Notes |
|---|---|---|
| `0x47` | `BLE_CMD_BT_UNPAIR` | Unbonds and disconnects (destructive). |
| `0x49` | `BLE_CMD_POST_49` | Master-only no-op. |
| `0x4A` | `BLE_CMD_SYNC_DISPLAY` | ESB sync / display refresh poke. |
| `0x4B` | `BLE_CMD_NOTIFICATION_SEND` | Push notification message. |
| `0x4C` | `BLE_CMD_NOTIFICATION_CLEAR` | Delete notification message. |
| `0x4D` | `BLE_CMD_MTU_SET` | Marks app session as established (`[0x4D, 0xFB]`). |
| `0x4E` | `BLE_CMD_TEXT_SET` | Paged text (480-byte firmware buffer cap, NO bounds check!). |
| `0x4F` | `BLE_CMD_NOTIF_AUTO_DISPLAY_SET` | Set notification auto-display. |
| `0x50` | `BLE_CMD_DASHBOARD_LOCK_SET` | Master-only dashboard-state probe (NOT a display mode initializer). |
| `0x51` | `BLE_CMD_QUICK_NOTE_UPDATE_TASK` | Trigger quick-note task update. |
| `0x52` | `BLE_CMD_TRANSCRIBE_CONTROL` | Live word-by-word streaming text with cursor. |
| `0x53` | `BLE_CMD_TRANSCRIBE_STATUS` | 6-byte keepalive (`53 06 00 <seq> <op> <data>`) every 5s **only while `0x52` is active**. |
| `0x54` | `BLE_CMD_EVENAI` | Even AI v2 control & text updates. |
| `0x55` | `BLE_CMD_EVENAI_STATUS` | Even AI v2 status. |
| `0x56` | `BLE_CMD_EVENAI_EXIT` | Even AI v2 exit. |

## Incoming Reports (`0xF1`, `0xF4`, `0xF5`)

- `0xF1`: LC3 microphone audio chunk from right arm.
- `0xF4`: Debug/log output (ASCII payload after `0xF4`; enable via `"#l0"`, disable via `"#l1"`).
- `0xF5`: Gesture, wear, battery, charging, and state events (`data[1]` = subcode, `data[2]` = optional payload):

| Subcode | Event | Payload / Notes |
|---|---|---|
| `0x00` | Close active surface | Double-tap over active text surface, or echoed by right lens after `0x18`. |
| `0x01` | Single tap | Forwarded **only** when `0x4E` surface type is 7–11 (`0x3x`–`0x6x`), onboarding, teleprompter ready, EvenAI v2 listening, or calibration. Tagged by tapped arm (`L`/`R`). |
| `0x02` | Head up | Tilt-up detected. |
| `0x03` | Head down | Tilt-down detected. |
| `0x04` | Silent mode enabled **or thermal alert** | `fuel_gauge.c:187` also emits `F5 04` for abnormal temperature (60–120 °C or −50 to −20 °C). Do not assume every `F5 04` is a triple tap. |
| `0x05` | Silent mode disabled | Triple-tap exit. |
| `0x06` | Worn | Glasses placed on face. |
| `0x07` | Not worn | Glasses removed (outside case). |
| `0x08` | In case, lid open | Inside cradle, lid open. |
| `0x09` | Glasses charging | `data[2]`: `0x01` charging, `0x00` not charging (per arm). |
| `0x0A` | Glasses battery % | `data[2]`: `0..100` (per arm). Pushed automatically; no polling required. |
| `0x0B` | In case, lid closed | Inside cradle, lid closed. |
| `0x0E` | Case charging | `data[2]`: `0x01` charging, `0x00` not charging. |
| `0x0F` | Case battery % | `data[2]`: `0..100` (cached value from `get_pt_level()`). |
| `0x10` | Onboarding head-up hint | Internal onboarding event. |
| `0x11` | Bind complete | Sent on fresh BLE connect. |
| `0x12` | Brightness echo | `data[2]`: applied brightness `0..42` (auto-pushed ~15 s after connect and on changes). |
| `0x13`–`0x16` | Onboarding transitions | Internal onboarding steps. |
| `0x17` | Long press held | Left-arm hold start (right long-press is QuickNote and does not emit `F5 17/18`). |
| `0x18` | Long press released | Paired with `F5 17`. |
| `0x19` | Onboarding double tap | Internal onboarding event. |
| `0x20` | Double tap (host action) | Fires from idle only when double-tap action is configured for a host-handled feature. |
