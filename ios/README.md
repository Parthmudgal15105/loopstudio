# LoopStudio for iPhone and iPad

This folder holds the iOS app and the shared-code project it grew out of.

> **Untested on real hardware.** The newest work here (the tempo strip, a 1/2/4-bar count-in, the metronome and "Hear me" live monitoring) compiles, and its logic checks pass, but it was **never run on a real iPhone**. The 1.0 build without those features was tested on an iPhone 15 and in the Simulator.

## What's here

| Path | What it is |
|---|---|
| `Bounce.xcodeproj` | One project with three targets: **LoopStudio iOS** (iOS 26+, iPhone and iPad), **LoopStudio iOS UITests**, and **Bounce**, an older build of the Mac app |
| `iOS/` | The iOS app: SwiftUI views in `iOS/UI/`, an AVAudioEngine-based recorder, overdub calibration and alignment, a sampler instrument, library storage and Files import/export |
| `Shared/` | Code used by both platforms: models, MIDI data, music math, stem writing, take recovery |
| `Mac/`, `Bounce.swift`, `MIDI.swift` | The Mac app as of the iOS split. **The current Mac app is in [`../mac`](../mac)**, which has the 1.1 count-in and monitoring work this copy lacks |
| `iOSUITests/` | XCUITest suites: journeys, layers, library, instrument, calibration, Files, layout |
| `tests/` | Script-based checks (`run.sh`) and the UI test runner (`ui-test.sh`) |

## Build

```sh
./fetch-sounds.sh     # once: downloads the free sound banks (about 1.3 GB), verified by SHA-256
open Bounce.xcodeproj # choose the "LoopStudio iOS" scheme
```

Set your team and a bundle identifier you own under **Signing & Capabilities** to run on a device. Unsigned Simulator build, as CI runs it:

```sh
xcodebuild -project Bounce.xcodeproj -scheme 'LoopStudio iOS' -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The build checks that the sound banks exist. Without them, the build stops with a message telling you to run `./fetch-sounds.sh`. CI creates empty placeholder files instead, which is enough to compile but not to play instruments.

## Tests

```sh
./tests/run.sh                    # all script checks (needs the sound banks, a GUI session and a microphone)
LOOPSTUDIO_CI=1 ./tests/run.sh    # the subset that needs no sound banks, audio devices or GUI: models, export goldens, storage, layers, calibration, overdub alignment, iOS capture logic, Files transfer
./tests/ui-test.sh "iPhone 17 Pro Max"   # XCUITests on a Simulator by name (or pass a device UDID)
```

## iOS features

- Library of sketches with collapsible rows, Play and Open
- Record Voice, Guitar (audio input) or Piano MIDI (on-screen keyboard, full-width in landscape)
- Layers with mute, solo, per-layer loop and volume; waveform lanes
- Per-route overdub calibration so new layers line up with what you hear
- Files export of stems and `.mid`, and import from Files
- Dark by default, with Light and System appearance options
- New in the untested update: tempo strip, count-in of 1, 2 or 4 bars, metronome, and "Hear me" input monitoring
