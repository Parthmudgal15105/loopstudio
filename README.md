<div align="center">

<img src="docs/media/icon.png" width="96" alt="LoopStudio app icon">

# LoopStudio

**An audio sketchpad for Mac and iPhone. Catch a riff or a hummed melody, loop it, layer more ideas on top, and export the stems to Logic.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Platforms](https://img.shields.io/badge/platforms-macOS%2027%2B%20%7C%20iOS%2026%2B-lightgrey.svg)
[![Release](https://img.shields.io/github/v/release/Parthmudgal15105/loopstudio?include_prereleases&sort=semver)](https://github.com/Parthmudgal15105/loopstudio/releases)
[![Stars](https://img.shields.io/github/stars/Parthmudgal15105/loopstudio?style=social)](https://github.com/Parthmudgal15105/loopstudio/stargazers)

<img src="docs/media/hero.png" alt="LoopStudio on the Mac: a sketch with two guitar layers, a waveform, and the record button">

</div>

## The story

I built LoopStudio (called Bounce while I was building it) on my own, because musical ideas arrive at awkward moments and a full DAW is too slow to open for them. You hit R, play or hum, and the take is saved. Then you turn it into a loop and stack more layers on top. I submitted the Mac and iPhone apps to the App Store in November 2026, but they weren't accepted. Instead of reworking the app to fit, I'm releasing it here, free and open source.

## Features

**Capture**
- Record **Guitar** or **Voice** from any input device and channel, or play **MIDI** from a USB/Bluetooth keyboard, the on-screen keys, or the computer keyboard (A W S E D F T G Y H U J K).
- Press **R** to record and **Space** to play. Each take saves itself as a 24-bit WAV at the input's native sample rate.
- Count-in of 1, 2 or 4 bars, a metronome, and fixed 1, 2 or 4-bar takes.
- **Hear yourself while recording**: low-latency input monitoring through headphones, also during the input level check.
- If the app quits mid-take, the audio is repaired and recovered at the next launch.

**Shape**
- Tap the tempo, pick 1, 2 or 4 bars, and **Make loop**. Trimming never touches the original take.
- Layer overdubs while the loop plays, then rename, mute, solo and set the volume of each layer.
- Eight free sampled instruments, played offline through Apple's sampler: Salamander Grand Piano, an upright, electric piano, two guitars, bass, strings and a pad.
- "Need a spark?" prompts for when you sit down with nothing.

**Finish**
- Export to Logic: equal-length, numbered WAV stems (32-bit float), a `.mid` file for every MIDI layer, a `Read me.txt` with sample rates, and sound credits.
- No account, no analytics, no network. Recordings stay in a local library folder.

| Mac: MIDI | Mac: Options | iPhone: Sketch | iPhone: Keyboard |
|---|---|---|---|
| <img src="docs/media/mac-midi.png" width="230" alt="MIDI recording with on-screen keys"> | <img src="docs/media/mac-options.png" width="230" alt="Recording options: tempo, count-in, metronome, devices"> | <img src="docs/media/iphone-sketch.png" width="140" alt="A sketch with voice and guitar layers on iPhone"> | <img src="docs/media/iphone-keyboard.png" width="230" alt="Landscape MIDI keyboard on iPhone"> |

<sub>Screenshots are from the 1.0 App Store submission. The 1.1 changes (count-in length, monitoring, "Sketches" naming) aren't shown.</sub>

## What's in this repo

| Folder | What | State |
|---|---|---|
| [`mac/`](mac) | The Mac app: `Bounce.swift` + `MIDI.swift`, Xcode project, tests, user guide | Current. Includes the unreleased 1.1 work: count-in length, "Hear yourself" monitoring, blank-page start |
| [`ios/`](ios) | The iPhone and iPad app, plus the `Shared/` code it uses | Includes an unreleased update (tempo strip, count-in, metronome, "Hear me" monitoring) that was **never tested on a real iPhone** |
| [`web/`](web) | A small browser version (Web Audio + IndexedDB) | Works in current browsers; a simpler feature set |

The iOS work started by splitting the Mac app into `Shared/` and `Mac/` files, so `ios/Bounce.xcodeproj` also has a Mac target. That copy is older than `mac/`. Use `mac/` for the Mac app. Merging the two is the top item in [docs/GOOD_FIRST_ISSUES.md](docs/GOOD_FIRST_ISSUES.md).

## Install

**Mac**

Build it from source (see [Build from source](#build-from-source) below). A notarized DMG is planned, but it has to bundle about 1.3 GB of instrument sounds, so it isn't ready yet.

**iPhone and iPad**

LoopStudio isn't on the App Store, so build it from source and run it from Xcode. See [`ios/README.md`](ios/README.md).

**Web**

`cd web && npm run dev`, then open http://localhost:4173.

### Build from source

Requirements: a Mac with Xcode 27 or newer. The Mac app targets macOS 27 and the iOS app targets iOS 26. There are no package dependencies.

```sh
git clone https://github.com/Parthmudgal15105/loopstudio.git
cd loopstudio/mac
./fetch-sounds.sh        # once: downloads the three free sound banks (about 1.3 GB) and checks their SHA-256
open Bounce.xcodeproj    # scheme "Bounce", product LoopStudio.app
```

To run a signed build, choose your own team under **Signing & Capabilities** and change the bundle identifier (`com.parth.bounce`) to one you own. The projects ship with an empty `DEVELOPMENT_TEAM`. For a quick build without Xcode, `./build.sh` compiles with `swiftc` and installs an ad-hoc signed app to `~/Applications/Bounce.app`.

Unsigned builds, as CI runs them:

```sh
xcodebuild -project mac/Bounce.xcodeproj -scheme Bounce -configuration Release \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ios/Bounce.xcodeproj -scheme 'LoopStudio iOS' -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The sound banks aren't in Git because of their size (one is 1.2 GB). Their licenses (CC BY 3.0, CC0 and MIT) are in `mac/Sounds/README.md`. Both projects stop the build if they're missing. CI uses empty placeholder files, which compile but don't play.

## Usage

1. Choose **Guitar**, **Voice** or **MIDI** and press **R**. Press **R** again to stop. The take is saved.
2. Open **Options**: tap the tempo, choose 1, 2 or 4 bars, and press **Make loop**. Adjust the start to skip silence.
3. Put on headphones, turn on **Loop playback**, and press **R** to record a layer over the loop.
4. Mute, solo (**S**), rename and balance layers.
5. Press the export button and choose a folder. Import the numbered WAVs into Logic at the same position, or drop a `.mid` onto a software instrument track.

The full guide, including MIDI, devices and the reasoning behind the workflow, is in [`mac/README.md`](mac/README.md).

## Architecture

- **SwiftUI + AVFoundation + Core Audio.** On the Mac, recording uses a HAL input audio unit (`CaptureRecorder`) so a chosen device and channel are read directly. Playback uses `AVAudioPlayer`s started on a shared host time. Live monitoring copies the input into a small ring buffer that is capped to about 30 ms of latency.
- **MIDI.** `MIDI.swift` listens through CoreMIDI, renders notes with `AVAudioUnitSampler` and SoundFont banks, and keeps the raw performance so exports include a faithful `.mid`.
- **Library.** A folder of WAV/MIDI files plus `library.json`. Takes in progress are journaled, so a crash mid-recording can be repaired at the next launch. A library that can't be read is never overwritten.
- **iOS.** `AVAudioSession` + `AVAudioEngine` capture, measured per-route overdub calibration, and the same `Shared/` models and stem writer as the Mac, checked against golden WAV and MIDI files.
- **Tests.** Script-based checks compile the app's core with a test entry point and run it against a temporary library: export goldens, library corruption, recovery, MIDI and capture. The iOS app also has XCUITest suites.

## Privacy

LoopStudio has no account, analytics, advertising or network code. It uses the microphone or audio input only while you record or check the input level. Recordings, MIDI, titles, notes and settings stay in the local library folder. Export writes only to the folder you choose.

## Status

LoopStudio is **not actively maintained as a product**. Issues and pull requests are welcome, and I'll review them as time allows.

- The Mac 1.1 work (count-in length, "Hear yourself" monitoring) passes its checks, but monitoring was never judged by ear for latency or sound quality, and the new options weren't click-tested in the GUI. External interfaces and Bluetooth latency weren't tested either.
- The iOS update in `ios/` builds and passes its script checks but has **never run on a real iPhone**.

## Roadmap and ideas

- Merge the Mac app onto the shared `Shared/` code so Mac and iOS stop diverging.
- Latency calibration on the Mac, as the iOS app already has.
- Save less often during slider drags, and guard against the 4 GB WAV limit on very long takes.
- Search layer names and notes, not just titles.
- Move off deprecated AVAudioEngine and AudioUnit calls.

Starter tasks with file pointers are in [docs/GOOD_FIRST_ISSUES.md](docs/GOOD_FIRST_ISSUES.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Security reports go through [SECURITY.md](SECURITY.md).

## License

Code: [MIT](LICENSE) © 2026 Parth Mudgal. The sound banks downloaded by `fetch-sounds.sh` keep their own licenses: Salamander Grand Piano (CC BY 3.0, Alexander Holm), Upright Piano KW (CC0) and MuseScore General (MIT). See `mac/Sounds/README.md`.

---

<div align="center">

Part of **[Open Workshop](https://parthmudgal.com/open)**: free apps by Parth Mudgal

[localvoice](https://github.com/Parthmudgal15105/localvoice) ·
[loopstudio](https://github.com/Parthmudgal15105/loopstudio) ·
[contextgatherer](https://github.com/Parthmudgal15105/contextgatherer) ·
[localjudge](https://github.com/Parthmudgal15105/localjudge) ·
[gym](https://github.com/Parthmudgal15105/gym) ·
[threadmark](https://github.com/Parthmudgal15105/threadmark) ·
[focus](https://github.com/Parthmudgal15105/focus) ·
[closer](https://github.com/Parthmudgal15105/closer) ·
[appcycle](https://github.com/Parthmudgal15105/appcycle)

</div>
