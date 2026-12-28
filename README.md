<p align="center">
  <img src="docs/assets/logo-v3.png" alt="NOOP" width="72">
</p>

<h1 align="center">NOOP, a personal fork</h1>

This is my own copy of [NOOP](https://github.com/ryanbr/noop), an offline companion app for WHOOP straps.
It reads the strap over Bluetooth, stores everything on the phone and works out sleep, recovery and strain
there, with no account and no cloud.

I use it every day and change it to fit what I need. It is public so that anyone who finds something useful
here can read it, copy it or build on it.

> [!IMPORTANT]
> **This is a personal project, not a maintained release.** There are no ready-made downloads, no support and
> no promise that a change suits your setup. For the original app, its downloads and its community, go to
> [ryanbr/noop](https://github.com/ryanbr/noop).

## What it is tested on

Only the devices I own:

| Device | Status here |
|---|---|
| iPhone 15 Pro | Used daily |
| WHOOP 4.0 | Used daily |
| Polar H10 chest strap | Used in some workouts |
| WHOOP 5.0 / MG, Oura and other devices | Code inherited from NOOP and its contributors; not tested here |
| Android | Code inherited; most of my changes are iPhone-only and I do not run the Android app |
| macOS | Built and unit-tested during development, not used day to day |

## What is different from the original

Beyond fixes and features merged from other contributors, the main changes made here are:

**Workouts and heart rate**
- A chest strap's heart rate is preferred over the wrist, and the workout says which device recorded it.
- The heart-rate source can be chosen when starting a workout, and NOOP returns to the WHOOP afterwards.
- A workout warns when heart rate stops arriving.
- A recorded workout can be edited from its own screen, with a sport picker.
- A session that another app already wrote to Apple Health is not written a second time.

**Coach**
- When the online provider is busy, the Coach retries, tries a lighter model, then uses Apple's on-device
  model. The daily brief can also fall back to a fixed summary.

**Storage**
- A large database is compacted without losing data (2.2 GB became 1.4 GB on my phone).
- Raw motion, respiration, SpO2 and skin-temperature readings are **deleted after 60 days**. Heart rate, R-R
  intervals and all daily results are kept.
- An interrupted backup can no longer pass for a complete one.

**Other**
- Reworked daily stress score and battery estimate, a configurable heart-rate window on Today, and a large
  revision of the European Portuguese translation.

The full list is in the [commit history](https://github.com/jvascopf/noop/commits/personal). Notes on
experiments, such as [SpO2 on the WHOOP 4.0](docs/personal/WHOOP4_SPO2_FEASIBILITY.md), are in
[`docs/personal`](docs/personal).

## No automated checks

The original repository runs GitHub Actions on every change: builds for each platform, tests, translation and
source checks. **They are turned off in this fork.** The workflow files are still in `.github/workflows`
because they come from the original, but nothing runs them here.

I run the relevant tests and builds on my Mac before most changes. Nobody else checks them, and Android is
rarely built. If you use this code, run the tests yourself.

## Building it for an iPhone

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and an Apple ID.

1. Copy `Config/BundleIdSecrets.example.xcconfig` to `Config/BundleIdSecrets.xcconfig` and fill in your own
   bundle prefix and `DEVELOPMENT_TEAM`.
2. Connect the iPhone and run:

   ```bash
   Tools/personal/install-ios.sh
   ```

3. The first time, trust the developer profile on the iPhone, under Settings → General → VPN & Device
   Management.

With a free Apple ID the app stops opening after 7 days and has to be installed again; the data stays on the
phone. [`docs/IOS.md`](docs/IOS.md) and [`docs/BUILD.md`](docs/BUILD.md) have the details.

## Contributing

Issues are closed here. Fixes that would help everyone belong in the
[original project](https://github.com/ryanbr/noop). You are welcome to fork this one and take it your own way.

## Credits and licence

NOOP is the work of its original authors and [many contributors](https://github.com/ryanbr/noop/graphs/contributors).
This fork keeps their full history, and includes work that contributors proposed to the original and that had
not been merged there. See [`ATTRIBUTION.md`](ATTRIBUTION.md) and [`NOTICE`](NOTICE).

It is released under the same [PolyForm Noncommercial License 1.0.0](LICENSE): free to use, change and share
for non-commercial purposes, keeping the licence and its notice.

> Required Notice: Copyright 2026 NoopApp

This project is not affiliated with or endorsed by WHOOP, Polar or Apple, and it is not a medical device. See
[`DISCLAIMER.md`](DISCLAIMER.md).

The original README, with the full feature list and protocol notes, is in [`README-NOOP.md`](README-NOOP.md).
