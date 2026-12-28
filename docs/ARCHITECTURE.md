# A.D.A Master Architecture & Phased Build Plan

A.D.A (**Autonomous Displayed Agent**) turns **Even Realities G1** smart glasses (stock firmware **v1.66**) into a calm, zero-polling personal HUD paired with **iPhone**, **Apple Watch Series**, **AirPods Pro**, an incoming **Pebble Index-01** microphone ring, **On-Device Quick Context** (NYC Subway, Commute, Calendar, Weather), and **xAI Grok Bot** (plus any MCP/webhook-capable agent) via a hardened **Hostinger VPS Gateway**.

The Xcode project, target, and scheme stay `COGOS` (`com.jackhu.cogos`; Watch companion `com.jackhu.cogos.watchkitapp`). The user-facing display name is `A.D.A`.

## Implemented foundation vs. roadmap

The iPhone owns a single `GlanceSession`. `ContextSources` provides on-demand cards. There is no gateway, voice loop, geofencing or continuous location source. Sections 1–5 below describe the intended product, not timing guarantees or deployed services.

- **On-demand deck.** Opening an idle, worn session requests a snapshot with a four-second wait budget. Nearby or pinned WTFT subway arrivals, the next EventKit event and current WeatherKit conditions are opt-in. Time, date and passive G1 battery readings are always available. `ContextBoard` supplies the same title and up to three rows for text and bitmap. Refreshing a phone preview does not light the glasses. Closing a session discards its snapshot and cancels outstanding source preparation.
- **Publish vs. interrupt.** Future producers call `publish(GlanceCard)` with a stable ID, short text pages (≤480 UTF-8 bytes each) and an absolute expiration. Updates replace the deck entry in place, never the page being read. `offer` additionally requests an interruption. Ambient cards never interrupt; contextual cards require idle and normal power; urgent cards can preempt nonurgent cards. Silent or unknown mode suppresses unsolicited cards. The user can still explicitly browse all fresh entries. Suppressed cards are not replayed later as alerts.
- **One interaction state.** `GlanceCommand` admits only show, next, previous and dismiss. The Lab Surfaces pane, Watch, phone controls and optional headphone motion navigate the same in-memory selection. Default `0x71` cards do not receive G1 `F5 01` taps. `ShowGlanceIntent` opens the deck. No gesture authorizes a sensitive operation. Watch controls require the frontmost Watch app and a reachable iPhone; commands aren't queued offline.
- **Presentation.** Only a worn, connected pair with an available display can present. Glances default to `0x4E 0x71` full-width plain text and await the master’s final redraw ACK. Stock v1.66 maps `0x3x` to Even AI. Cards also stay off `0x41`, `0x51`, `0x61`, and `0x54`. Firmware forwards `F5 01` temple taps only on Even AI types 7–11, so `0x71` loses G1 single-tap paging; Watch, phone, and headphone gestures still page. Double-tap close (`F5 00`) still works over the text surface. The optional monochrome board uses the parallel `0x15/0x20/0x16` transfer with a finite iOS background task for upload and exit. Duplicate selections don't extend the deadline. Exit after 10 seconds or earlier at source expiry; use text, 5 seconds, no contextual interruptions and no gesture startup under Low Power Mode, serious thermal state or either arm ≤15%. Stereo, pinned-text (`0x31`→`0x51` Even AI tap surface) and streaming probes remain lab-only.
- **Transactions.** Whole native updates and BMP uploads take FIFO turns, preserving per-eye concurrency within a BMP transfer. Echoed sequence/subcommand or CRC fields distinguish late replies where supported. Dismiss cancels outstanding work, drains issued writes and sends exit to available arms. No periodic BLE refresh.
- **Background limits.** [Motion callbacks](https://developer.apple.com/documentation/coremotion/cmmotionactivitymanager/startactivityupdates(to:withhandler:)) stop during suspension, [background pushes](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app) are best effort and [Watch shortcuts](https://developer.apple.com/documentation/swiftui/view/handgestureshortcut(_:isenabled:)) are scene-scoped. Treat each wake as an opportunity to revalidate freshness. Do not rely on exact scheduled BLE delivery or continuous background motion.

See [live card setup and hardware exercise](../COGOS/README.md#live-cards).

---

## 1. Core Design Principles (Solving the 4 Pain Points)

1. **Zero Hand-to-Temple Required:** Trigger, navigate or dismiss without touching the glasses. Keep sensitive authorization separate from navigation.
2. **Custom 2D & Stereoscopic 3D Visuals Beyond Stock Templates:** A two-speed `DisplayCompositor` pairs `<80 ms` native text surfaces (`0x4E`, `0x52`, `0x0A`) with anti-glare **576×136 1-bpp BMP cards** (`0x15/0x20/0x16`)—including **hardware ESB frame-locked per-eye stereoscopic 3D** (`leftBMP != rightBMP` streamed concurrently over `_L_` and `_R_`) for subtle multi-plane `z`-depth HUD hierarchy and off-axis 3D spatial navigation/compass widgets.
3. **Near-Zero Idle Battery Drain (Phone + Glasses):**
   - `[0x2C, 0x02]` on connect (`phone_is_ios = 1`) disables G1's 30 s idle disconnect without keepalive timers.
   - Zero 5 s dashboard polling, zero continuous GPS, zero G1 right-arm LC3 mic drain by default, and **zero VPN/Tailscale requirement on iPhone** over cellular.
   - Display uploads are **wear-gated** (`wearState == .worn`), content-hash deduplicated, and bounded by strict auto-clear TTLs.
   - AirPods `CMHeadphoneMotionManager` is armed **strictly while an interactive card is lit** on the lenses (`0` IMU samples when dark).
4. **No False Head-Up Triggers at Multi-Monitor Desks:** A low-power **Posture Engine** switches head-up strictly **ON (`08 06 00 seq 03 00`)** vs **OFF (`08 06 00 seq 03 02`)** at your **single fixed calibrated angle** (never a variable angle—zero guessing).
5. **No "Ambient Conversate" Always-On Mic:** Dropped by design (conversational latency, eye-contact break, beamformed mic physics, and continuous HFP battery burn). Replaced by intentional 2-second micro-turns and proactive pushes.

---

## 2. Multi-Wearable Ergonomic Contract & Graceful Degradation

Each device owns one unambiguous job:

| Device | Role | Owns | Never Does |
|---|---|---|---|
| **Even G1 (v1.66)** | **Eyes** *(silent HUD)* | 576×136 visual output + passive wear/head-up events (`F5 06/07/08`, `F5 02/03`) | Primary mic; mandatory temple touching |
| **Apple Watch Series** | **Hands & Haptics** | Taptic feedback, Digital Crown navigation, Double Tap next, explicit dismiss | Long-form reading on wrist |
| **AirPods Pro** | **Voice & Reflexes** | On-demand nod (next) and shake (dismiss) while a card is active; future intentional voice turns | Idle IMU polling; hijacking Music/Podcast stem controls |
| **Pebble Index-01** *(incoming)* | **Fingertip PTT** | Eyes-free, wrist-free push-to-talk feeding `InputBus` | Special-case display/backend logic |
| **iPhone** *(in pocket)* | **Local Brain & Router** | BLE transport, Posture Engine, On-Device Context Deck, Display Compositor, single HTTPS/APNs link to VPS | 24/7 GPS polling; background timers; mandatory Tailscale on 5G |

### Graceful Degradation Matrix

| Active Kit | Start an Active Turn | Mic Priority | Scroll / Dismiss | Feedback |
|---|---|---|---|---|
| **Full kit** *(Ring + Watch + AirPods + G1 + iPhone)* | Pebble ring press · Watch | Ring → AirPods | AirPods Nod/Shake · Watch Crown / Double Tap | Watch Taptic + AirPods earcon |
| **Watch + AirPods + G1 + iPhone** | Watch Complication / Smart Stack · Action Button / Siri `AppIntent` | AirPods → Watch | AirPods Nod/Shake · Watch Crown / Double Tap | Watch Taptic + AirPods earcon |
| **Watch + G1 + iPhone** *(no AirPods)* | Watch Complication / Smart Stack · `AppIntent` | Watch → iPhone | Watch Crown / Double Tap · head-down | Watch Taptic (silent audio) |
| **AirPods + G1 + iPhone** *(no Watch)* | iPhone Action Button / Back Tap / Siri `AppIntent` | AirPods | AirPods Nod/Shake · head-down | AirPods earcon |
| **G1 + iPhone only** *(minimum kit)* | Action Button / Back Tap / Siri `AppIntent` · **G1 left-temple hold (`F5 17/18`)** | iPhone mic | Phone Previous/Next · double-tap (`F5 00`) · head-down. G1 L/R tap (`F5 01`) pages only on the lab Even AI surface (`0x4E 0x31`→`0x51`) | Visual-only on lenses |

---

## 3. System Topology: Two Brains, One Gateway

A.D.A splits intelligence cleanly by physics—**spatial/instant context stays on iPhone**, while **agentic/cloud work flows through one single server boundary (`ada-gateway` on Hostinger VPS)** at **\$0 extra LLM API cost** (using your flat-rate **Grok Bot subscription** + free iOS 26 on-device primitives).

```text
  Grok Bot (/home/box) ──(Public HTTPS via cloudflared: /mcp)──┐
  MacBook Agents       ──(Tailnet tailscale0 only: /mcp)      ──┼─►┌───────────────────────────────┐
  Home Raspberry Pi    ──(Tailnet tailscale0 only: /v1/push)  ──┘  │ Hostinger VPS: ada-gateway    │
                                                                   │ • MCP: glasses_push_card,     │
                                                                   │   glasses_confirm,            │
                                                                   │   glasses_reply,              │
                                                                   │   glasses_status              │
                                                                   │ • Forwards /v1/turn ->        │
                                                                   │   Grok Bot Webhook Trigger    │
                                                                   │ • Direct APNs HTTP/2 (.p8)    │
                                                                   └──▲─────────────────────────┬──┘
                          1. Single iOS Server Boundary:              │                         │
                             HTTPS POST /v1/turn, /v1/confirm,        │                         │ 2. Apple APNs
                             /v1/status (Keychain + Secure Enclave)   │                         │    (alert +
                             — NO iPhone Tailscale needed on 5G       │                         │     content-available:1)
                                                                      │                         ▼
┌─────────────────────────────────────────────────────────────────────┴────────────────────────────┐
│ iPhone in Pocket — A.D.A (Sleeps at 0% CPU between BLE / Geofence / APNs / Watch events)         │
│                                                                                                  │
│  ┌──────────────────────────────┐  ┌───────────────────────────┐  ┌───────────────────────────┐  │
│  │ Posture Engine (Zero GPS)    │  │ On-Device Context Deck    │  │ InputBus & Local Reflexes │  │
│  │ • CMMotionActivityManager    │  │ • NYC Subway (WTFTClient  │  │ • Watch WCSession         │  │
│  │ • CLMonitor Work/Home/Subway │  │   + 200m CLMonitor ring)  │  │ • AirPods Mic + Nod/Shake │  │
│  │ • Work/DND Focus AppIntent   │  │ • Saved Commutes (MapKit) │  │ • Pebble Index-01 slot    │  │
│  │ • Binary Head-Up 0x08 ON/OFF │  │ • Calendar (EventKit)     │  │ • Free iOS 26 STT + local │  │
│  │   (fixed calibrated angle)   │  │ • WeatherKit + Reminders  │  │   FoundationModels router │  │
│  └──────────────┬───────────────┘  └─────────────┬─────────────┘  └─────────────┬─────────────┘  │
│                 └────────────────────────────────┼──────────────────────────────┘                │
│                                                  ▼                                               │
│                     ┌────────────────────────────────────────────────────────┐                   │
│                     │ DisplayCompositor & Arbitrator                         │                   │
│                     │ • Fast (<80 ms): 0x4E toast/pages · 0x52 · 0x0A        │                   │
│                     │ • Rich: 576×136 inset in 640×200 BMP (0x15/20/16)      │                   │
│                     │ • Wear-gated · hash-deduped · TTL auto-clear           │                   │
│                     └────────────────────────────┬───────────────────────────┘                   │
└──────────────────────────────────────────────────┼───────────────────────────────────────────────┘
                                                   ▼
                                    Even Realities G1 (Stock v1.66)
```

---

## 4. Subsystems in Detail

### 4.1 Automatic Posture Engine (Solving Stacked Desk Monitors)

Head-up angle is **never** varied dynamically—muscle memory stays 100% predictable. Instead, A.D.A toggles head-up strictly **ON** (`08 06 00 <seq> 03 00`) or **OFF** (`08 06 00 <seq> 03 02`):

| Posture | Trigger & Anti-Flap Hysteresis | Head-Up (`0x08`) | Active Behavior |
|---|---|---|---|
| **Desk** | Inside Work/Desk `CLMonitor` zone + `CMMotionActivity == .stationary` for **≥90–120 s** *(or instant via Work Focus `AppIntent`)* | **OFF (`0x02`)** | Looking at upper monitor never wakes lenses. Calendar **T-5m**, Grok Bot pushes, `glasses_confirm`, and explicit voice turns work normally. |
| **Commute** | **10–15 s** of confident `.walking` / `.cycling` / `.automotive`, or entering a 200 m Subway station fence | **ON (`0x00` or custom `F5 02`)** | Pre-arms **NYC Subway + Commute cards**; Watch Crown cycles live Card Deck. |
| **Casual** | Stationary outside Desk zone (Work Focus off) | **ON** | Clock, Weather, Next Event, Pinned Reminders, Grok pushes. |
| **Focus / DND** | DND Focus `AppIntent`, busy meeting rule, or manual Watch toggle | **OFF + Firmware Silent (`03 0C`)** | Parks G1 IMU loop at 1 Hz; holds passive pushes; exits silently via `[0x03, 0x0A, 0x01]`. |

*(Note from `imu_fusion.c:393`: even when `0x08` is `0x02` [None], the glasses still emit `F5 02` / `F5 03` over BLE without drawing the stock dashboard—letting A.D.A either ignore `F5 02` at your desk or drive a 100%-custom HUD card on head-up if desired after Gate 0 latency testing.)*

### 4.2 On-Device Quick Context Deck (~0% Idle Battery)

Rebuilds the favorite local cards without continuous GPS or 5 s timers:
1. **NYC Subway Arrival Board (`WTFTClient` + `CLMonitor`):**
   - On significant location shifts (exiting an outer ~600 m neighborhood fence), fetches the nearest ~10 NYC subway stations once and registers **200 m hardware geofences** (`CLMonitor.CircularGeographicCondition`, handled by iOS Wi-Fi/cell/motion silicon).
   - Use a station event or request to refresh arrivals for both directions, independently of any recommendation. [MapKit transit](https://developer.apple.com/documentation/mapkit/mkdirectionstransporttype/transit) provides ETA only, not transfer itineraries.
2. **Calendar Next-Up (`EventKit`):** Reconcile on calendar changes and app wakes; use system notifications for time-based alerts, not assumed exact app wakes.
3. **Weather & Status (`WeatherKit`):** Refreshed lazily on neighborhood shift or >30 min stale on glance.
4. **Quick Reminders & Local Timers:** Instant local creation/display via free on-device iOS 26 `Speech` + `FoundationModels` intent router (`<150 ms`, offline).

### 4.3 Two-Speed Display Compositor, Stereoscopic `z`-Depth & Anti-Glare Card Grammar

- **Priority Lanes:** `Critical (confirm / timer) > ActiveTurn > ContextualCard > Idle`.
- **Optical & Battery Rule:** All 576×136 1-bpp BMP cards target **<15–20% lit pixels** (sharp green legibility, minimal waveguide bloom, low JBD013VGA micro-LED current).
- **Per-Eye Stereoscopic `z`-Depth Hierarchy (`G1StereoRenderer`):**
  - Stock v1.66 validates `0x16` independently per arm. Parallel BLE uploads overlap; 90 chunks × 14 ms + 250 ms settle already budgets 1.51 seconds before encoding and ACKs. Reserve these for graphics that justify it.
  - **3 Semantic Depth Planes (`ui_raster_height.c` waveguide sign convention: `+d` = Left `+d`, Right `-d`):**
    - `Far (-2…-4 px)`: recessed ambient chrome, corner brackets, and divider rules so the eyes look effortlessly *through* secondary structure.
    - `Mid (0 px)`: primary readable text anchored at the user's calibrated focal plane (**MTA Subway Board**, meeting details, Grok replies).
    - `Near (+4…+8 px, opaque silhouette occlusion)`: floating foreground callout badges, urgent departure alerts, `ConfirmCard` action pills, and **off-axis parallel-frustum 3D spatial widgets** (`Δy = 0` perspective turn-chevron carpet & compass waypoints).
- **4 Reusable BMP Templates (Mono or Stereo `z`-Layered):**
  1. `BannerCard` — icon + headline + 1-line subhead (Meeting T-5m, Quick Reminder saved, Agent toast).
  2. `SplitHUDCard` — left hero metric/clock/station + recessed divider + right 2–3 structured rows + optional popped foreground alert pill (**MTA Subway Board**, Custom HUD, Weather).
  3. `ConfirmCard` — prompt and detail directing the user to review on a trusted device. Dismissing the card never authorizes the request.
  4. `DetailCard` / `SpatialNavCard` — title + 3-row body/checklist or off-axis 3D perspective turn chevron + `1/N` indicator for Watch Digital Crown scrolling.

### 4.4 Hardened Hostinger VPS Gateway (`ada-gateway`) & \$0-API Grok Bot Loop

Single server boundary for iOS (`https://ada.<vps-domain>`), zero extra per-token API cost:

1. **Security Model:**
   - **Zero open public VPS ports:** Expose public HTTPS exclusively through an outbound **Cloudflare Tunnel (`cloudflared`)** (`ufw` blocks public inbound; SSH/admin over `tailscale0` only).
   - **Interface & token separation:** MacBook agents (Antigravity, Claude Code, Codex) and your home Raspberry Pi connect over **`tailscale0` (`100.x.y.z`)**; xAI Grok Bot gets a dedicated, least-privilege `Bearer` token scoped strictly to the Glasses MCP tools.
   - **Push-only APNs `.p8` key on VPS:** Never store the Admin App Store Connect key on the VPS—use a dedicated APNs-only `.p8` key. Keep `com.jackhu.cogos` **off** G1's `0x04` ANCS allowlist (`whitelist.c:117-132`) so APNs wakes A.D.A without triggering a duplicate stock popup.
   - **Approvals:** Require explicit review of the exact operation in a separate trusted iPhone or Watch UI. A hardware signature alone cannot establish intent. Timeout or loss of connectivity must fail closed.
2. **Universal MCP + REST Tools Exposed by `ada-gateway`:**
   - `glasses_push_card(template, title, lines, priority, ttl_sec)`
   - `glasses_confirm(question, detail, timeout_sec) -> { approved, via, signature_verified }` *(blocks up to `timeout_sec` until iPhone posts signed decision)*
   - `glasses_reply(turn_id, text, card?)` *(delivers immediately down open `/v1/turn` SSE stream if still active, or falls back seamlessly to APNs if async)*
   - `glasses_status() -> { worn, posture, battery, updated_at }`
3. **Single Inbound Voice Path (`iPhone → VPS → Grok Bot Webhook Trigger`):**
   - Free on-device iOS STT transcribes speech → local reflex router handles device/timer/reminder/deck commands in `<150 ms` → everything else `POST`s to `VPS /v1/turn` with `{ turn_id, prompt, local_context }` (1-line nearby subway/calendar/posture summary) → VPS triggers your **Grok Bot Webhook Trigger** (covered by your flat-rate Grok Bot sub) and streams or APNs-pushes `glasses_reply` back to your lenses.

---

## 5. Phased Implementation Roadmap

### Phase 0 — Full Protocol & Stereoscopic 3D Hardware Lab on `v2.1.0` *(Shipped on `main`)*
- On-device verification tools on the Lab tab (`Protocol`, `Stereo`, `Surfaces`, `Logs`):
  1. Seamless `2.0.0 → 2.1.0` BLE adoption + `iOS Mode (0x2C 0x02) = Confirmed` (`M/S` firmware decode) + zero-polling idle link stability.
  2. **Posture & Gate 0 Protocol Probes:** `0x08` Head-Up Suppress (`0x02`) vs Dashboard (`0x00`) with live `F5 02/03` tilt counters, `0x03` Silent Mode (`0x0C` / `0x0A 0x01`), `0x3B` / `0x26 0x02` hardware raster/depth gears, `0x39` running screen readback, and the `0x4E` pre-toast → `0x15` upload transition test.
  3. **Stereoscopic Per-Eye 3D Lab:** Parallel `L ‖ R` vs Serial `L → R / R → L` upload strategies, Eye-ID + Nonius vernier + 6-step disparity ladder (`-8..+12 px`), 3-plane `z`-layered Spatial HUD with foreground occlusion, off-axis 3D perspective nav carpet, and interactive 3D volumetric wireframe cube to lock in comfortable `Δx` / `Δy` bounds before Phase 1.

### Phase 1 — Display Compositor, Spatial `z`-Layered Cards & Posture Engine (iOS)
- Promote calibrated `G1StereoCalibration` defaults (`nearDisparityPx`, `farDisparityPx`, `rightVerticalTrimPx`) into `DisplayCompositor` (priority lanes, `wearState == .worn` gate, SHA-256 BMP dedupe, TTL auto-clear) + anti-glare mono/stereo templates (`BannerCard`, `SplitHUDCard`, `ConfirmCard`, `DetailCard`, `SpatialNavCard`).
- Build `PostureEngine` (`CMMotionActivityManager` + `CLMonitor` Desk/Home zones + `SetADAPostureIntent` for Work/DND Focus Shortcuts driving `0x08` and `0x03`).

### Phase 2 — On-Device Quick Context Deck (iOS)
- Port & upgrade `WTFTClient`, `TransitSource`, and `CommuteSource` (`CommuteParser`/`CommuteFormatter` + `LocationPickerView`) onto **`CLMonitor` 200 m station geofences** + one-shot demand refresh (zero continuous GPS).
- Add event-driven `CalendarCardSource` (`EventKit` `T-10m`/`T-5m`), lazy `WeatherCardSource` (`WeatherKit`), and local Reminders/Timers.

### Phase 3 — `ada-gateway` (Hostinger VPS) + APNs Proactive Push & Grok Bot Loop
- Build `ada-gateway` service (Streamable HTTP MCP + REST `/v1/*` + direct HTTP/2 APNs sender + Secure Enclave P-256 signature verification + Grok Bot Webhook forwarder), deployed behind `cloudflared` + `tailscale0`.
- Add APNs registration, Secure Enclave keypair signing, background `didReceiveRemoteNotification` card rendering, and `/v1/turn` client in A.D.A.

### Phase 4 — Additional hands-free inputs
- Basic Watch, headphone motion and App Intent controls moved into the shared foundation above. Future work includes intentional voice input, earcons, Complication/Smart Stack launch and offline intent routing.

### Phase 5 — Pebble Index-01 Ring Adapter
- Drop in `PebbleIndexInputSource` behind `InputBus` once hardware arrives.
