#!/bin/zsh
# Usage: tests/packaged-sounds.sh path/to/Bounce.app
# Checks that a built app works with only its packaged sounds: no source-tree fallback, no BOUNCE_SOUNDS_DIR.
set -eu
cd "$(dirname "$0")/.."
BOUNCE_APP=${1:?Pass the built Bounce.app}
BOUNCE_CHECK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-packaged-checks.XXXXXX")
trap 'rm -rf "$BOUNCE_CHECK_DIR"' EXIT
(cd "$BOUNCE_APP/Contents/Resources/Sounds" && shasum -a 256 -c SHA256SUMS)
# The release binary must not carry the source-tree sound path.
EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$BOUNCE_APP/Contents/Info.plist")
if ! strings "$BOUNCE_APP/Contents/MacOS/$EXECUTABLE" > "$BOUNCE_CHECK_DIR/binary-strings"; then print -u2 'FAIL: could not read release binary.'; exit 1; fi
if grep -qF "$PWD" "$BOUNCE_CHECK_DIR/binary-strings"; then print -u2 'FAIL: release binary references the source tree.'; exit 1; fi
# A cloned copy keeps the bundle layout; the check runs as that bundle's executable, away from the source tree.
cp -cR "$BOUNCE_APP" "$BOUNCE_CHECK_DIR/Bounce.app"
python3 - "$BOUNCE_CHECK_DIR/Core.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0])
PY
cp MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift tests/PackagedSoundsCheck.swift "$BOUNCE_CHECK_DIR/"
swiftc -parse-as-library -D BOUNCE_PACKAGED_ONLY "$BOUNCE_CHECK_DIR/Core.swift" "$BOUNCE_CHECK_DIR/MIDI.swift" "$BOUNCE_CHECK_DIR/StudioLibrary.swift" "$BOUNCE_CHECK_DIR/StudioCapture.swift" "$BOUNCE_CHECK_DIR/StudioPlayback.swift" "$BOUNCE_CHECK_DIR/StudioExport.swift" "$BOUNCE_CHECK_DIR/Models.swift" "$BOUNCE_CHECK_DIR/MIDIData.swift" "$BOUNCE_CHECK_DIR/TakeRecovery.swift" "$BOUNCE_CHECK_DIR/MusicMath.swift" "$BOUNCE_CHECK_DIR/StemWriter.swift" "$BOUNCE_CHECK_DIR/PackagedSoundsCheck.swift" -o "$BOUNCE_CHECK_DIR/Bounce.app/Contents/MacOS/PackagedSoundsCheck" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
cd "$BOUNCE_CHECK_DIR"
env -u BOUNCE_SOUNDS_DIR BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/library" "$BOUNCE_CHECK_DIR/Bounce.app/Contents/MacOS/PackagedSoundsCheck"
