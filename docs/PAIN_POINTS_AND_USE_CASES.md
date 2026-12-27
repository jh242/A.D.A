# A.D.A — Pain Points and Use Cases

Recorded from Jack's Antigravity session on the MacBook Pro, December 27, 2026 (session "Review Outstanding Items", `a37b0493-0b60-4a49-8347-3abdca16490f`). That session committed the clean-slate v2.1.0 work as `cc99cee` but never committed these pain points and use cases as their own document. Jack's wording is kept as he wrote it.

## Jack's plan (1:16 AM ET)

> Okay here's the general plan.
>
> 1. Assemble and integrate externally sourced protocol decomps for even g1 firmware. https://github.com/JohnRThomas/even_realities_decomp/tree/1.66_exact is a great example, I'm sure there are others.
> 2. Rewrite the base communication layer and wipe all other ideas for the glasses.
> 3. Plan from scratch to solve the following usecases and pain points:
>    a. I hate lifting my hands up to my temple to use the glasses. We need to figure out more contextual and synergistic ways to use the glasses. I have airpods pro, an apple watch as well as an incoming pebble index-01 microphone ring.
>    b. The current firmware's pre-canned displays are very limiting in terms of what we can do. I would like to do some sort of custom display
>    c. We will find out why from the bluetooth decomp but the current implementation drains both my phone and glasses battery

## Decisions Jack confirmed in that session (1:19 AM ET)

The session asked three questions before starting. Jack's answers:

1. **Firmware target:** Stock v1.66 firmware only (safe, no flashing — use 0x15 BMP, 0x06 canvas, 0x0A hybrid, 0x52/0x54 text)
2. **Wipe depth:** Total wipe down to bare G1 comms + custom display + debug harness first (re-add AI later)
3. **Hands-free input paths for the Phase 4 architecture:** Apple Watch companion (WatchConnectivity wake, Double Tap / Action Button, Watch voice, scroll/dismiss), AirPods Pro (mic routing + on-demand CMHeadphoneMotionManager nod/shake while display is active), Contextual / zero-touch triggers (significant location / geofence, calendar proximity, wear/head-up)

The Pebble Index-01 ring option was offered for the Phase 4 architecture and was not selected. The plan Jack approved kept an `InputSource` protocol ready for the Pebble Index-01 later.
