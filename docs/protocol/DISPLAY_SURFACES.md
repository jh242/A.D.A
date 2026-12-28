# Stock v1.66 Display Surfaces

All four display paths below run on stock v1.66 firmware with **zero flashing**. Because inter-leg ESB sync does not relay display payloads, **write every surface packet sequence to both left (`L`) and right (`R`) arms**.

## 1. Custom 1-bpp BMP (`0x15` / `0x20` / `0x16` / `0x18`)

Source: `src/storage/file_storage.c`, `src/notify/demo_image.c`.

Allows arbitrary monochrome graphics rendered from SwiftUI / CoreGraphics onto the full **576×136** active window. Firmware still parks persist task 16, but types 12–14 blit the uploaded image and skip Even AI chrome.

### BMP Format (Native `640×200` Framebuffer vs Hardware-Verified `638×152` Visible Bounds)
- **Full firmware framebuffer:** `GUI_SCREEN_WIDTH = 640`, `PANEL_FB_ROWS = 200` (`src/gui/gui.h:16-19`, `src/include/glasses_state.h:379`), matching `DEMO_IMAGE_SIZE = 0x3EBE` (`16,062 B` = `62 + 80 × 200`).
- **Why bare `576×136` BMPs clip at the top:** Stock UI (`0x4E`, Dashboard, Notifications) places its `576×136` content inset at `(gui_screen_x_offset = 32, gui_screen_y_offset = 32)` (`src/gui/gui.c:1307-1327`). `get_demo_image_source_from_flash()` (`src/notify/demo_image.c:120-134`) bypasses both offsets and copies BMP rows straight into `panel_buffer[0..height-1]` at `(0, 0)`.
- **Hardware-verified visible bounds (G1 #57, `H:0/D:1`, `v2.1.0 build 47` Ruler test):**
  - **Vertical (`Y`):** **`48..199`** (`152 px` tall; rows `0..47` sit above the waveguide cutoff).
  - **Horizontal (`X`):** **`0..637`** (`638 px` wide; columns `638..639` are dropped by the firmware SPI flush bug in `ui_even_ai.c:191` / `jbd_panel_flush.c:33`, where `x_end = 639` integer-divides `639 / 2 = 319` bytes).
  - **Centered `576×136` safe origin:** **`(originX = 31, originY = 56)`** (`x = 31..606`, `y = 56..191` — 31 px L/R margins, 8 px T/B margins).
- **Legacy `576×136` size:** `62 + 72 × 136 = 9,854` bytes (kept as a Lab toggle).
- **Full `640×200` size:** `62 + 80 × 200 = 16,062` bytes (`90` chunks at `182 B` ATT MTU, well below the `255`-chunk `uint8_t` index cap).
- **Header:** **62 bytes** = 14-byte `BITMAPFILEHEADER` + 40-byte `BITMAPINFOHEADER` + 8-byte 2-color `RGBQUAD` palette, bottom-up rows (`y = height - 1` down to `0`).
- **Polarity (`demo_image.c`):** `pixelto4bithex_for_flash(~buf[i], width, y)` inverts every source byte — **bit `0` = lit green pixel, bit `1` = dark/off pixel**. Use an `invert` toggle during hardware testing to confirm palette/polarity expectations.

### Transfer Framing
1. Prepend 4-byte **big-endian flash destination address** `0x001C0000` (`[0x00, 0x1C, 0x00, 0x00]`) to the raw BMP bytes:
   `stream = [0x00, 0x1C, 0x00, 0x00] + bmpData` (`16,066` bytes for `640×200`, or `9,858` bytes for `576×136`).
2. Compute IEEE 802.3 **CRC-32** (`0xedb88320`, initial `0`, inverted input/output) over the **entire `stream`** (including the 4-byte address prefix!).
   - `file_storage.c` updates `LAST_FILE_CRC` with `&msg.data[1], 4` first, then each flushed flash block.
3. Split `stream` into chunks sized to the live ATT write limit (180 B payload at iOS's 182 B cap; firmware max 194 B). Prefix each chunk with:
   `[0x15, UInt8(chunkIndex & 0xFF), ...payload]`
   - **Pacing (`file_msgq` depth 30):** Stream chunks at **`~14 ms`/chunk** on iOS (matching the physical BLE air rate) so `file_msgq` never silently evicts unread chunks while `storage_commit_thread` erases 4 KB MX25R6435F NOR flash sectors. Avoid firing `0x27`/`0x01`/`0x06 0x01` immediately before uploading so `storage_commit_thread`'s 5 s debounce loop (`file_storage.c:262-271`) does not stall commits.
4. Finalize upload:
   `[0x20, 0x0D, 0x0E]` (ACK `data[1] == 0xC9` fires **immediately on enqueue**, *before* `storage_commit_thread` finishes flashing the last 4 KB sector and computing `LAST_FILE_CRC` — `ble_proto.c:2847-2883`, `file_storage.c:176-240`).
5. **Post-`0x20` flash-commit settle:** Wait ~`250 ms` (configurable in Lab) before sending `0x16` so `LAST_FILE_CRC` matches cleanly and returns **`ACK 0xC9`** instead of a spurious **`ERR 0xCA`**.
6. Verify CRC & display:
   `[0x16, crcBE3, crcBE2, crcBE1, crcBE0]` (ACK `data[5] == 0xC9` on match, `0xCA` on mismatch)
   - *Debug aid:* Send ASCII `"#l0"` (`BLE_DEBUG = 1`) to stream firmware `crc cal end crc32_value ...` and `enqueue_file is full` logs over `0xF4` (`"#l1"` disables).
7. Hide / exit back to idle:
   `[0x18]`

### Per-Eye Stereoscopic 3D (`L != R` BMP Upload & Hardware ESB Frame-Lock)
Source: `src/ble/ble_proto.c:2867-2883`, `src/storage/file_storage.c:229-241`, `src/ui/ui_even_ai.c:185-192`, `src/ui/ui_raster_height.c:16-47`.

Stock v1.66 supports **true binocular per-eye stereoscopic 3D** with zero firmware modifications:
- **Independent Flash & CRC Verification:** Left (`_L_` slave) and Right (`_R_` master) each write their incoming `0x15` stream to their own local NOR flash at `0x001C0000` and check `0x16` (`BLE_CMD_BITMAP_SHOW`) against their **own local `LAST_FILE_CRC`**. Send `leftBMP` + `[0x16, crcLeftBE]` to `_L_` and `rightBMP` + `[0x16, crcRightBE]` to `_R_`. ESB never overwrites pixel data in `panel_buffer`.
- **Hardware ESB Frame-Lock Barrier:** On `0x16`, each arm decodes its own `0x001C0000` BMP into its own `panel.panel_buffer` (`get_demo_image_source_from_flash()`), then sets `dash_buf->type = 0x0c` (Left/slave) and `0x0d` (Right/master). In `ui_even_ai.c:185-192`, neither arm calls `_reflash_fb_data_to_lcd` until ESB sync advances both to `0x0e` (`14`), flipping both JBD013VGA micro-LED panels on the **same ESB tick** with zero inter-eye tearing.
- **Parallel Dual-Arm BLE Streaming:** The two uploads overlap (`async let`). At 182 B per write, the default full panel requires 90 chunks per eye. The configured sleeps alone total 90 × 14 ms + 250 ms = 1.51 s, before encoding, backpressure and ACKs. Measure actual latency in the lab.
- **G1 Waveguide Disparity Sign Convention (`cal_panel_canvas_coord` in `ui_raster_height.c:16-47`):**
  - **Near / Pop-Out (crossed disparity):** shift Left eye **right (`+d` px)** and Right eye **left (`-d` px)** (stock `canvas_distance_gear = 1` uses `+22 / -22` px).
  - **Far / Recessed (uncrossed disparity):** shift Left eye **left (`-d` px)** and Right eye **right (`+d` px)** (stock `canvas_distance_gear = 9` uses `-16 / +16` px).
  - **Binocular Comfort Invariants:** keep vertical disparity strictly `Δy = 0` (off-axis parallel frustum projection, never toe-in cameras), reserve `~8–16 px` dark left/right window margins to avoid stereo window violations, apply opaque foreground occlusion silhouettes so near planes mask background rules cleanly per eye, and keep intra-frame text disparity spreads subtle (`-4…+8 px`).

## 2. Dashboard Custom Canvas (`0x06` sub `0x07` `DASHBOARD_SUB_PANE_CANVAS`)

Source: `src/ble/ble_proto.c` (`DASHBOARD_SUB_PANE_CANVAS`).

Injects a custom bitmap pane inside the firmware head-up dashboard (used by `citywalk`/map):
- Bytes `0..8`: `[0x06, lenLo, lenHi, seq, 0x07, totalLo, totalHi, idxLo, idxHi]`
- Single-packet header (`total == 1`):
  - `data[9]`: `disp_mode` (`0` or `1`)
  - `data[10]`: `area` (must be `4` for custom canvas)
  - `data[11]`: `citywalk_mode` (`3` updates arrow/bitmap overlay)
  - `data[12..13]`: LE `arrow_x` (rounded even; max `0x108` in mode 0, `0x158` in mode 1)
  - `data[14..15]`: LE `arrow_y` (max `0x68`)
  - `data[16...]`: bitmap payload written into `panoramic_map_buf`

## 3. Hybrid Navigation Card (`0x0A` `BLE_CMD_NAVIGATION_INFO`)

Source: `src/ble/ble_proto.c` (`BLE_CMD_NAVIGATION_INFO`), `src/ui/ui_navigation_map.c`.

Structured card combining 5 firmware-rendered text slots with optional bitmap chunks (much faster than a full 9.8 KB BMP).

- **Init (sub `0x00`):** `[0x0A, 0x06, 0x00, seq, 0x00, 0x01]` → echoes 6-byte ACK `[0x0A, 0x06, 0x00, seq, 0x00, 0x00]` on success (`ble_proto.c:2216`; `0x01` on error at `:2258`).
- **Text slots (sub `0x01`):**
  `[0x0A, lenLo, lenHi, seq, 0x01, direction, xLo, xHi, yLo, yHi, eta\0, distance\0, road\0, turnDistance\0, speed\0]`
  - `x` (`UInt16` LE) is bounds-checked `<= 488` (`0x1E8`).
  - `y` (`UInt16` LE) is bounds-checked `<= 136` (`0x88`).
  - No separator byte between `yHi` and `eta`.
  - Strings are null-terminated UTF-8.
  - Firmware renders an animated directional chevron sprite loop (`ui_navigation_map.c`) internally for `direction` values `0x01..0x23` from a single text-slot packet.
- **Icon bitmap (sub `0x02`)** and **Map bitmap (sub `0x03`)**: chunked bitmap overlays.
- **End (sub `0x05`):** `[0x0A, 0x06, 0x00, seq, 0x05, 0x01]`
- Note: Master expects periodic sync within ~19 s while navigation card is open.

## 4. Fast Text Surfaces (`0x4E`, `0x52`/`0x53`, `0x54`)

### Paged Text (`0x4E` `BLE_CMD_TEXT_SET`)
- Header per chunk (9 bytes): `[0x4E, seq, totalChunks, chunkIdx, screenStatus, posHi, posLo, currentPage, maxPage, ...utf8]`
- **CRITICAL FIRMWARE BUG:** The receiver copies into a **480-byte buffer with NO bounds check**. Hosts MUST truncate UTF-8 to `<= 480` bytes on code-point boundaries.
- Chunk payload max: 191 bytes (200-byte packet total).
- Screen status high nibble selects the surface. **`0x3x` is Even AI.** Types 7–11 (`0x3x`–`0x6x`) draw the Even AI layout (`ui_even_ai_task`, 472 px, `x = 0x58..0x230`) and forward `F5 01` taps. Default A.D.A cards use `0x71`.
  - `0x3x` (type 7): **Even AI displaying.** `0x31` opens that surface, 16 s stay, emits `F5 01` L/R taps, and can flash the stock “Even AI listening...” entry screen.
  - `0x4x` (type 8): **Even AI display complete**, 8 s stay.
  - `0x5x` (type 9): **Even AI manual mode.** `0x51` pins the tap-enabled layout (no auto-dismiss) when sent **after** `0x31`. Clean page swaps with no flash. *(Does nothing if sent directly from idle; overlays awkwardly if sent after `0x71`.)*
  - `0x6x` (type 10): **Even AI network error**; stops the mic.
  - `0x71` (type 15): full-width 576 px plain text, no Even AI chrome. Single taps stay firmware-local.
- Deferred final ACK from master: `4E C9 <seq> <totalChunks> <lastChunkIdx>` fires *after* redraw completes.

### Live Word-by-Word Streaming (`0x52` / `0x53`)
- Init: `[0x52, 0x06, 0x00, 0x00, 0x01, 0x01]`
- Stop: `[0x52, 0x06, 0x00, seq, 0x01, 0x00]`
- Text update: `[0x52, lenLo, lenHi, seq, 0x02, 0x02, 0x00, line, 0x00, confirmed(0/1), 0x00, 0x00, ...utf8, 0x0A]`
  - Official app uses `line = 1` (`"\n"`) as cursor/header marker and `line = 2` for up to 3 visible wrapped lines (~43 chars/row).
- Keepalive (**ONLY while `0x52` stream is active**): `[0x53, 0x06, 0x00, seq, op, data]` every 5 s resets the 30 s transcribe timeout.

### Even AI v2 (`0x54`)
- Sub `0x01`: state (`1` listening, `2` stop mic, `3` ready, `0` idle).
- Sub `0x02` / `0x03` / `0x04`: framed text updates with LE length header.

## Brightness Quirks (Verified in `1.66_exact`)

1. **Auto-brightness suspended during task `0x10`:** Displaying `0x4E` or `0x15` forces `auto_brightness = 0` until `0x18` exits to idle. Re-send `[0x01, 0x00, 0x01]` after `0x18` if auto-brightness is desired and ever appears stuck.
2. **Manual level acts as a floor under auto:** Sending `0x01 0x2A 0x01` locks brightness at 42 even with auto enabled. Always send `[0x01, 0x00, 0x01]` for full-range auto brightness.
3. **Ambient light sensor is on the right arm only** (`opt3007`), and lux `0` reads as "no change" (covering with a finger won't dim).
