#!/bin/zsh
set -eu
cd "$(dirname "$0")"
BOUNCE_APP="$HOME/Applications/Bounce.app"
for bank in SalamanderGrandPiano UprightPianoKW MuseScore_General; do
  [[ -s "Sounds/$bank.sf2" ]] || { print -u2 'Sound library missing. Run ./fetch-sounds.sh once, then build again.'; exit 1; }
done
mkdir -p "$BOUNCE_APP/Contents/MacOS" "$BOUNCE_APP/Contents/Resources"
swiftc -parse-as-library Bounce.swift MIDI.swift -o "$BOUNCE_APP/Contents/MacOS/Bounce" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
cp Info.plist "$BOUNCE_APP/Contents/Info.plist"
if [[ -f Bounce.icns ]]; then cp Bounce.icns "$BOUNCE_APP/Contents/Resources/Bounce.icns"; fi
if [[ -d Sounds ]]; then mkdir -p "$BOUNCE_APP/Contents/Resources/Sounds"; cp -R Sounds/. "$BOUNCE_APP/Contents/Resources/Sounds/"; fi
codesign --force --deep --sign - "$BOUNCE_APP"
