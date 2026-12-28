# A.D.A — Autonomous Displayed Agent

A.D.A turns [Even Realities G1](https://www.evenrealities.com/g1) smart glasses running stock v1.66 firmware into an on-demand personal display. The iPhone app has Home, Lab and Settings. Hardware tools live on Lab.

## What it does

- **Browse live information:** check both directions at a nearby or pinned NYC subway station, your next calendar event, local weather, time and G1 battery. [Set up cards](COGOS/README.md#live-cards) and preview them without glasses.
- **Keep hands off the temples:** open with Apple Watch, Shortcuts or optional head-up. Navigate with the Watch or optional headphone gestures. Default cards use plain `0x4E 0x71` text; G1 single-tap paging stays on the lab Even AI surface.
- **Choose the display:** fast native text or a custom monochrome board sent over dual BLE. Cards expire automatically, without background polling or continuous GPS.

Pure Swift / SwiftUI. iOS 26+. Bundle ID: `com.jackhu.cogos`. The home-screen name is A.D.A. The Xcode project, target, scheme, and module stay `COGOS` so signing and Xcode Cloud keep working. Built almost entirely through agentic coding (Claude), with architecture and product direction by me — see `docs/` for design docs and migration plans.

## Getting started

See [`COGOS/README.md`](COGOS/README.md) for Xcode project setup. The `.xcodeproj` is regenerated from `project.yml` via [XcodeGen](https://github.com/yonaskolb/XcodeGen).

TestFlight and App Store Connect builds, using the shared API key and no manual Xcode sign-in, are in [`docs/RELEASING.md`](docs/RELEASING.md).

## Layout

```
COGOS/          Swift / SwiftUI app source
docs/           Design docs and migration plans
```

## License

See [LICENSE](LICENSE).
