# Good first issues

Concrete starter tasks, each sized for one pull request. Comment on the matching GitHub issue (or open one with this title) before starting so work isn't duplicated. Line numbers drift; search for the function names.

Before opening a pull request, run the checks in [CONTRIBUTING.md](../CONTRIBUTING.md).

---

## 1. Test the iOS update on a real iPhone and report back

**Why.** The newest iOS work (tempo strip, 1/2/4-bar count-in, metronome, "Hear me" monitoring) compiles and passes its logic checks, but it has never run on a physical iPhone. This needs no code to start, just a device and headphones.

**Where.** `ios/iOS/UI/SketchView.swift` (the controls), `ios/iOS/AudioSessionInput.swift` (`InputMonitoring`), `ios/iOS/OverdubInput.swift` (count-in click scheduling).

**Acceptance.**
- An issue or pull request that lists the device, iOS version and headphones, and checks: count-in length is right for 1, 2 and 4 bars; the take starts on the downbeat after the count-in; the metronome keeps time through the take; "Hear me" is audible with wired headphones, with a rough note on latency.
- Any bug found has a minimal fix or a clear reproduction.

## 2. Don't rewrite the whole library on every slider tick

**Why.** `Studio.save()` encodes and writes all of `library.json` on every edit, including each volume-slider movement and each keystroke in a title. With a large library this is wasted disk I/O on the main thread.

**Where.** `mac/Bounce.swift`: `func save()` and its callers (`edit { … }`).

**Acceptance.**
- Saves are coalesced (for example, a short debounce, or saving when a drag or text edit ends) while quit, window close and recording still save immediately.
- `./tests/run.sh` passes, including the library-corruption checks, and a new check covers "many edits, one write".

## 3. Guard free-length takes against the 4 GB WAV limit and a full disk

**Why.** A free-length take can run until WAV's 4 GB size limit or until the disk fills. Neither is checked, so a very long take could end up truncated.

**Where.** `mac/Bounce.swift`: `CaptureRecorder` (`consume`, `record`) and `Studio.beginRecording`.

**Acceptance.**
- Recording stops cleanly with a clear message before reaching the WAV size limit, or when free disk space drops below a safe margin.
- A check in `mac/tests/CaptureChecks.swift` simulates the limit (for example, with an injectable byte cap) and verifies the take is saved and playable.

## 4. Search layer names and notes, and show "No results"

**Why.** The sidebar search only matches sketch titles, and an empty result shows an empty list with no explanation.

**Where.** `mac/Bounce.swift`: `var visibleIdeas` and the `sidebar` view.

**Acceptance.**
- Search matches sketch titles, layer names and note text, case-insensitively.
- With no matches, the list shows "No sketches match" and a way to clear the search.

## 5. Don't silently reset an unreadable `removed-layers.json`

**Why.** The main `library.json` is protected: if it can't be read, it's preserved, copied and reported. The undo file for removed layers isn't. If it's corrupt, it's replaced with an empty list.

**Where.** `mac/Bounce.swift`: `loadLibrary()` and `save()`; the existing pattern for `library.json` is the model.

**Acceptance.**
- A corrupt `removed-layers.json` is kept, copied for recovery and reported once, as `library.json` is.
- A new case in `mac/tests/LibraryChecks.swift` covers it.

## 6. Clear the AVAudioEngine and AudioUnit deprecation warnings

**Why.** Building the Mac app on the current SDK prints a batch of deprecation warnings (sampler loading, manual rendering, older Audio Unit calls). They're harmless today and will break later.

**Where.** `mac/MIDI.swift` and `mac/Bounce.swift`; the build log lists every site.

**Acceptance.**
- The Mac target builds without deprecation warnings, or each remaining one has a short comment explaining why it stays.
- No behaviour change: `./tests/run.sh` passes with the real sound banks.

## 7. Port the Mac 1.1 changes onto the shared-code Mac target (larger)

**Why.** The repo has two Mac apps. `mac/` is current. `ios/Bounce.xcodeproj` holds an older copy that was split into `Shared/` and `Mac/` so the iOS app could reuse it. Every Mac fix now has to be made twice. This is the most valuable cleanup, and it's bigger than the other tasks here.

**Where.** Compare `mac/Bounce.swift` with `ios/Bounce.swift` + `ios/Mac/*.swift` + `ios/Shared/*.swift`. The 1.1 changes are `LiveMonitor`, `CaptureRecorder.tap`, `countInBars`, `monitorInput`/`updateMonitor()`, `startNewIdea()`, the Options UI changes and the "Sketches" wording.

**Acceptance.**
- The `Bounce` target in `ios/Bounce.xcodeproj` has every behaviour of `mac/`, and `ios/tests/run.sh` (full, with sound banks) passes.
- The project moves to the repo root (or `mac/` is removed), and the README, CI and CONTRIBUTING are updated.

## 8. Latency calibration on the Mac

**Why.** The iOS app measures each audio route's round-trip delay and shifts overdubs to line up. The Mac app has no latency correction, so overdubs through an interface or Bluetooth land late.

**Where.** iOS reference: `ios/iOS/Calibration.swift`, `ios/iOS/CalibrationRunner.swift`, `ios/iOS/OverdubAlignment.swift`. Mac: `CaptureRecorder` and `Studio.beginRecording` in `mac/Bounce.swift`.

**Acceptance.**
- A "Calibrate" action in Options measures the current input/output pair and stores an offset per route.
- New overdubs are shifted by that offset. A manual override exists, and the original audio isn't altered.
