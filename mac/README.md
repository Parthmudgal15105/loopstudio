# LoopStudio for Mac: user guide

A local Mac audio sketchpad for guitar phrases, humming, and layered song ideas. The app was called Bounce during development, so the code, the build script and the library folder still use that name.

## Quick start

1. Open Bounce from the Dock. Choose **Guitar**, **Voice**, or **MIDI** and press the red record button, or R. Space plays/pauses. Guitar and Voice use the selected audio input; their device/channel choices are remembered separately. Allow microphone access when macOS asks. MIDI recording does not require microphone access.
2. Play a short guitar phrase and stop. Recording is saved automatically as a mono, 24-bit WAV at the selected input’s native sample rate.
3. Open Options. Tap the phrase’s tempo, choose 1, 2, or 4 bars, and Make loop. Set Start or use the playhead to skip any silence. The original take stays saved.
4. With headphones on, enable Loop playback and press Record a layer. Existing layers play from zero while your new humming or guitar layer records. Stop to save it. To hear yourself, turn on "Hear yourself while recording" in Options (headphones only; it also works during the microphone input check). Count-in can be Off, 1, 2 or 4 bars.
5. Rename layers, adjust playback volume, or mute them.
6. Use the export icon at the top right for Logic. Choose a destination; Bounce creates a folder named after the sketch. Import the WAV files (numbered and named after each layer, 32-bit float) into Logic at the same timeline position. `Read me.txt` lists each file's sample rate and channels, and warns when layers use different sample rates. Exported stems have equal duration; shorter layers repeat when Loop playback is enabled, otherwise they are padded with silence. Export retains original levels, including muted layers, for mixing in Logic.

Loop playback repeats each file at its own duration. For musical alignment, trim the first phrase before layering. Tap tempo and meter set the duration of bar-based loops; they do not quantize or time-stretch your playing. There is no automatic latency correction. Wired headphones or an audio interface are preferable for overdubs; Bluetooth introduces delay. Live microphone and overdub timing must be checked with your hardware.

Choose input and output devices in Options. These choices affect Bounce only. Multichannel inputs expose a channel selector; channel 1 is the default. Recording starts after a short scheduling lead-in (~0.15 seconds). Command-N starts a new sketch; R on a sketch that already has layers records an overdub. Options includes an optional one-bar count-in (the transport counts down the beats), a recording metronome, and automatic recording lengths of 1, 2, or 4 bars.

## MIDI and free instruments

Choose **MIDI** to play a connected USB/Bluetooth MIDI keyboard. All connected MIDI inputs are listened to automatically. Options lets you select a specific keyboard and adjust reverb. If you have no controller, play the on-screen keys or use A W S E D F T G Y H U J K for one chromatic octave. The keyboard icon shows/hides the keys, and the minus/plus controls change the typing octave. Typing into recording titles and search fields still edits text normally. R starts/stops recording; Space plays/pauses. The speaker-slash button silences stuck MIDI notes.

The sound menu has eight choices: Salamander Grand Piano, Warm Upright, Electric Piano, Acoustic Guitar, Clean Guitar, Warm Bass, Strings, and Soft Pad. They are played locally through Apple's sampler. The installed sound banks take about 1.5 GB of disk space and work offline. [Sound sources and licenses](Sounds/README.md) include attribution for Alexander Holm's Salamander piano, the FreePats upright, and MuseScore General. Sound credits are included in exports.

MIDI takes save a stereo, 24-bit WAV with the chosen sound and reverb, plus the original note/controller performance in the library and a `.mid` file. Velocity, sustain, pitch bend, and channel messages are preserved. Layering, mute/solo, volume, trimming, and loop export work with MIDI layers alongside guitar and vocal audio. Trimming also trims the MIDI performance; exported repeating layers repeat their MIDI notes. Changing the sound menu affects new takes; saved layers retain their recorded sound.

Logic export includes matching WAV and MIDI files. To use a Logic piano or synth, import the `.mid` onto a software instrument track and select that Logic instrument. The WAV is the already-rendered Bounce sound, so choose which version of that layer to use. MIDI note editing is done in Logic. Bounce does not detect notes from ordinary guitar or vocal audio; MIDI guitars/controllers can use the MIDI input, while normal guitar and voice are captured as audio.

## When you have no idea

Use S on a layer to solo it; click S again to return to the mix. Only one layer is soloed at a time. Soloing a muted layer unmutes it. Volume, mute, and solo affect playback, while Logic export keeps the original recordings.

Click “Need a spark?” Starting prompts cycle through familiar chords, three-note phrases, muted-string rhythm, voice-first capture, a mood, rhythmic variation, and revisiting an old sketch. The seven-step path is:

1. Capture a small seed.
2. Make a repeatable phrase.
3. Hum over it without needing lyrics.
4. Mark a memorable hook.
5. Create one contrasting section.
6. Record a rough beginning–main part–contrast–return performance.
7. Export the sketch and move into Logic.

These prompts are our synthesis, not a claim that all artists follow one best process. Skip or revisit steps freely.

## Research behind the workflow

- [Ableton: Simple Sounds](https://makingmusic.ableton.com/simple-sounds): capture the musical idea with simple sounds or an acoustic instrument before sound design distracts you.
- [Grand River: composing by playing](https://www.ableton.com/en/blog/catch-up-on-the-first-loop-session-with-grand-river/): stay connected to the instrument and ready to capture ideas.
- [Flying Lotus: sketchbook to stage](https://www.ableton.com/en/blog/flying-lotus-from-the-sketchbook-to-the-stage/): keep an archive of starting points and refine detailed mixes later.
- [Ableton: Arbitrary Constraints](https://makingmusic.ableton.com/arbitrary-constraints): small restrictions help reduce decision paralysis.
- [TAETRO: start-to-finish session](https://www.ableton.com/en/blog/learn-how-to-build-a-track-from-start-to-finish-with-taetro-and-push-3/): develops a track by layering groove, guitar, and vocals.

## Files and build

`./build.sh` (a quick, ad-hoc signed build without Xcode) installs to `~/Applications/Bounce.app`.
Library: `~/Library/Application Support/Bounce` for `./build.sh` builds (WAV originals and library.json). Set `BOUNCE_DATA_DIR` to use a different folder, for example a temporary one while testing.
First source checkout: `./fetch-sounds.sh` downloads and verifies the free sounds. Rebuild: `./build.sh`.
Xcode build: open `Bounce.xcodeproj` (shared scheme `Bounce`, App Sandbox, product name LoopStudio). Its library lives in the app container, `~/Library/Containers/<bundle id>`. Set your own team and bundle identifier under Signing & Capabilities. Help → LoopStudio Privacy & Help describes what the app stores and accesses.

The app uses no cloud service or external AI. Guided tasks are built-in prompts. Back up the entire library folder to preserve recordings and metadata together.

## Verification

CoreChecks.swift checks audio loading, non-destructive trimming, multitrack seek, volume/mute, loop settings, metadata persistence, and aligned/repeated WAV export using generated test audio in a temporary library. It does not verify physical microphone capture, hardware latency, or musical quality.

MIDIChecks.swift checks old-library compatibility, MIDI packet parsing, held notes/sustain across trims, repeated MIDI export, independent Apple MIDI-file import, exact stereo frame limits, and offline rendering of every bundled sound. A virtual CoreMIDI keyboard exercises live input, piano audio capture, MIDI preservation, automatic overdub duration, count-in/metronome, trim, export, and reload in a temporary library. LibraryChecks.swift checks that an unreadable `library.json` is never overwritten by saving or quitting. Run all suites with `./tests/run.sh`; `./tests/packaged-sounds.sh <Bounce.app>` checks all eight instruments using only a built app's packaged sounds. External MIDI controllers, interfaces, Bluetooth latency, and subjective sound quality still need checking with your hardware.

Fixed recording limits are enforced by audio-frame count, not a UI timer. The metronome is playback only; use headphones to keep its sound out of microphone recordings. Input/output, recording length, count-in, and metronome settings persist across app launches.

Live verification: recorded one-bar takes at 240 BPM in 4/4 (one second), with count-in and metronome enabled. Both the default-route take and an overdub using explicitly selected MacBook Air microphone/speakers saved exactly 48,000 frames at 48 kHz. External interfaces and Bluetooth latency were not tested. Test recordings used a temporary library, separate from user sketches.
