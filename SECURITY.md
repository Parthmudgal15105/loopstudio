# Security policy

## Supported versions

LoopStudio is no longer developed as a product. Fixes land on the `main` branch only.

## What counts as a security issue

LoopStudio has no accounts, server or network code. It reads the microphone only while recording or checking the input level, and it reads and writes files in its own library folder and in folders you choose. Please report privately:

- A crafted audio, MIDI or library file that crashes the app in an exploitable way, or makes it read or write outside its library or the chosen folder.
- Anything that records audio when the UI doesn't show that it's recording.
- Anything that sends data off the device.
- Build or fetch scripts that could run untrusted code. `fetch-sounds.sh` verifies every download by SHA-256, and a way around that check counts.

Ordinary bugs go in a normal issue.

## How to report

Use GitHub's private vulnerability reporting: open the **Security** tab of this repository and choose **Report a vulnerability**. Include steps to reproduce and, if possible, a minimal sample file.

You can expect an acknowledgement within a week. This is a volunteer-maintained project, so a fix may take longer; proposed patches are welcome.
