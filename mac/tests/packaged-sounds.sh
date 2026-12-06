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
if strings "$BOUNCE_APP/Contents/MacOS/Bounce" | grep -qF "$PWD"; then print -u2 'FAIL: release binary references the source tree.'; exit 1; fi
# A cloned copy keeps the bundle layout; the check runs as that bundle's executable, away from the source tree.
cp -cR "$BOUNCE_APP" "$BOUNCE_CHECK_DIR/Bounce.app"
python3 - "$BOUNCE_CHECK_DIR/Core.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0])
PY
cp MIDI.swift tests/PackagedSoundsCheck.swift "$BOUNCE_CHECK_DIR/"
swiftc -parse-as-library -D BOUNCE_PACKAGED_ONLY "$BOUNCE_CHECK_DIR/Core.swift" "$BOUNCE_CHECK_DIR/MIDI.swift" "$BOUNCE_CHECK_DIR/PackagedSoundsCheck.swift" -o "$BOUNCE_CHECK_DIR/Bounce.app/Contents/MacOS/PackagedSoundsCheck" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
cd "$BOUNCE_CHECK_DIR"
env -u BOUNCE_SOUNDS_DIR BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/library" "$BOUNCE_CHECK_DIR/Bounce.app/Contents/MacOS/PackagedSoundsCheck"
