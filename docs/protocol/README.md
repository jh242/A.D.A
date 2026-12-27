# Even Realities G1 Protocol Reference (Stock v1.66)

Receiver-verified protocol reference for the Even Realities G1 smart glasses running stock firmware **v1.66**.

## External Sources & Confidence Hierarchy

When sources disagree, prefer higher-ranked evidence:

1. **Receiver source (highest authority on packet structure & firmware gates):**
   - [`JohnRThomas/even_realities_decomp`](https://github.com/JohnRThomas/even_realities_decomp/tree/1.66_exact) — branch `1.66_exact` (commit `435c138`, 2026-11-05). 100% matched app-core + net-core C source (`app_update.bin` and `net_core_app_update.bin` rebuild byte-identical to shipped v1.66).
2. **Live v1.66 HCI snoop captures & on-device tests:**
   - [`Cheddies1/even-g1-companion`](https://github.com/Cheddies1/even-g1-companion) — HCI snoops reconciled against `1.66_exact` (`docs/protocol-reference.md`, `docs/firmware-decomp-notes.md`, `docs/firmware-decomp-display-relay.md`, `docs/FINDINGS-*.md`).
3. **Open-source firmware & simulator references:**
   - [`JohnRThomas/Even-G1-Firmware`](https://github.com/JohnRThomas/Even-G1-Firmware) — open-source replacement firmware & Renode simulator regression suites.
   - [`LabbeSimon/G1_Extended`](https://github.com/LabbeSimon/G1_Extended) — low-level Android client reference.
   - [Gadgetbridge `G1Constants`](https://gadgetbridge.org/) — community opcode mapping (lower authority than `1.66_exact` when mismatched).

> [!NOTE]
> `1.66_exact` proves what the parser accepts, stores, and gates. Live device captures still validate real-world rendering, timing, and optical polarity.

## Reference Documents

- [OPCODES.md](OPCODES.md) — Complete v1.66 opcode catalogue (`PUT`/`GET`/`POST`/reports), sub-commands, and `0xF5` event map.
- [DISPLAY_SURFACES.md](DISPLAY_SURFACES.md) — Exact byte layouts for 1-bpp BMP (`0x15`/`0x20`/`0x16`/`0x18`), dashboard canvas (`0x06 sub 7`), hybrid navigation card (`0x0A`), and text surfaces (`0x4E`, `0x52`/`0x53`, `0x54`).
- [POWER_AND_BLE.md](POWER_AND_BLE.md) — Battery-drain root causes verified in `1.66_exact` and zero-polling BLE rules for iOS.

## Core Hardware & Transport Invariants

| Invariant | Detail | Source |
|---|---|---|
| MCU architecture | Dual Nordic nRF5340 (app core + `hci_rpmsg`/ESB net core), one per arm | `1.66_exact` `README.md` |
| GATT Service (NUS) | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` | Nordic UART Service |
| TX Characteristic (phone → glasses) | `6E400002-B5A3-F393-E0A9-E50E24DCCA9E` (write without response) | `ble_nus.c` |
| RX Characteristic (glasses → phone) | `6E400003-B5A3-F393-E0A9-E50E24DCCA9E` (notify) | `ble_nus.c` |
| Arm roles | **Right (`_R_`) is master** (`is_master == 1`); **Left (`_L_`) is slave** (`is_master == 2`). *(Note: one comment in `glasses_state.h` mislabels this; `ble_ancs.c` confirms `_R_` is master.)* | `ble_ancs.c:868-891` |
| ANCS ownership | Left arm connects with `CBConnectPeripheralOptionRequiresANCS: true` so iOS delivers system notifications and marks `phone_is_ios`. | `ble_ancs.c`, live iOS tests |
| Inter-leg relay | ESB sync carries **state/indices only**, NOT display payloads. `0x06`, `0x0A`, `0x15`, `0x1E`, `0x4E`, `0x52`, `0x54` MUST be written to **both** arms. | `ble_req.c`, `firmware-decomp-display-relay.md` |
| Length validation | Bytes `[1..2]` are a **little-endian `UInt16` total length** on `0x06`, `0x0A`, `0x1E`, `0x22`, `0x50`, `0x52`, `0x53`, `0x54`. Mismatch logs `packet length error` and silently drops the packet. | `ble_proto.c` |
| Generic ACK codes | `0xC9` = done / OK, `0xCA` = error, `0xCB` = more chunks expected. | `ble_proto.c` |
| ATT MTU | L2CAP SDU RX MTU 496, ATT MTU 498 (`CONFIG_BT_L2CAP_TX_MTU=498`). | `prj.conf` |
| Display panel | JBD013VGA micro-LED (640×480 hardware, windowed by stock v1.66 to **576×136** active area). | `panel.h`, `demo_image.c` |
