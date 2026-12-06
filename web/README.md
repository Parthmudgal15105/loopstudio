# LoopStudio for the web

A small browser version of the LoopStudio idea: record a phrase from the microphone, loop it, and layer more takes on top. It is plain HTML, CSS and JavaScript (no framework, no build step) using Web Audio for capture and IndexedDB for storage.

## Run it

```sh
cd web
npm run dev        # serves public/ at http://localhost:4173
npm test           # node:test checks for capture start and audio import
```

Any static file server works; `npm run dev` just uses Python's built-in one. Browsers only allow microphone access on `localhost` or HTTPS.

## What it does

- Mono microphone recording with a four-beat count-in and an optional click
- Free length or fixed 1, 2, 4 or 8-bar takes
- Layered playback with per-layer loop, mute, solo and volume
- Waveform display and non-destructive trim with restore
- Audio import (downmixed to mono) and named sketches
- Aligned 16-bit WAV stem downloads; short stems repeat when Loop is on, otherwise they're padded with silence

## Limits

Recordings live only in this browser's IndexedDB: clearing site data removes them, so export regularly. There's no MIDI, time stretching or latency compensation, and no import from the Mac library. Use wired headphones for overdubs.

`vercel.json` is an optional static-hosting config that serves `public/` with a microphone-only permissions policy.
