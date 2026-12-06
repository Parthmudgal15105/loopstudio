# Contributing to LoopStudio

Thanks for your interest. Focused pull requests (one fix or one feature) are the easiest to review.

## Before you start

- Open an issue first for anything larger than a bug fix.
- [docs/GOOD_FIRST_ISSUES.md](docs/GOOD_FIRST_ISSUES.md) lists concrete starter tasks.
- This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Layout

- `mac/` is the current Mac app. Most of it is in two files, `Bounce.swift` and `MIDI.swift`, written in a compact style. Match it when editing, or split code out into new files in a separate, behaviour-neutral pull request.
- `ios/` is the iPhone and iPad app (`iOS/`), the cross-platform code (`Shared/`), and an older Mac target. Don't fix Mac bugs only in `ios/Mac/`. Fix them in `mac/`, or do the merge described in the good first issues.
- `web/` is a separate, dependency-free browser version.

## Setup

You need a Mac with Xcode 27 or newer.

```sh
cd mac && ./fetch-sounds.sh     # once, about 1.3 GB; repeat in ios/ if you work on the iOS app
```

The app names and library folder still say "Bounce" (the working name). Leave the library path and the file formats alone: existing users' libraries depend on them.

## Checks

Run these before opening a pull request:

```sh
# Mac
xcodebuild -project mac/Bounce.xcodeproj -scheme Bounce -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
(cd mac && ./tests/run.sh)

# iOS
xcodebuild -project ios/Bounce.xcodeproj -scheme 'LoopStudio iOS' -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
(cd ios && ./tests/run.sh)
(cd ios && ./tests/ui-test.sh "iPhone 17 Pro Max")    # UI changes

# Web
(cd web && npm test)
```

`tests/run.sh` with no flags runs everything, including suites that render the real sound banks, record from your audio inputs into a temporary library, and open app windows. With `LOOPSTUDIO_CI=1` it runs only the suites that need none of that, which is what CI does. Tests always use a temporary `BOUNCE_DATA_DIR`, never your real library.

## Audio changes

Timing and latency bugs depend on hardware. In the pull request, say what you tested on: interface or built-in audio, wired or Bluetooth headphones, sample rate. "Untested on hardware" is a fine thing to write; it just needs to be said.

## Sound banks

Don't commit `.sf2` files. If you add an instrument, add its download, its SHA-256 and its license notes to `fetch-sounds.sh`, `Sounds/SHA256SUMS` and `Sounds/README.md`, and only use banks whose licenses allow redistribution.
