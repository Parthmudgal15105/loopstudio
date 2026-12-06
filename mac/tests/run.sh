#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
BOUNCE_CHECK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-core-checks.XXXXXX")
python3 - "$BOUNCE_CHECK_DIR/Core.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/CoreChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Core.swift" MIDI.swift -o "$BOUNCE_CHECK_DIR/checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/library" "$BOUNCE_CHECK_DIR/checks"
python3 - "$BOUNCE_CHECK_DIR/Library.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/LibraryChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Library.swift" MIDI.swift -o "$BOUNCE_CHECK_DIR/library-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/corrupt-library" "$BOUNCE_CHECK_DIR/library-checks"
if [[ -z "${LOOPSTUDIO_CI:-}" ]]; then  # needs the real sound banks, audio hardware or a GUI session; skipped in CI
python3 - "$BOUNCE_CHECK_DIR/MIDICore.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0])
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/MIDICore.swift" MIDI.swift tests/MIDIChecks.swift -o "$BOUNCE_CHECK_DIR/midi-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/midi-library" "$BOUNCE_CHECK_DIR/midi-checks"
fi
if [[ -z "${LOOPSTUDIO_CI:-}" ]]; then  # records from real audio inputs; skipped in CI
python3 - "$BOUNCE_CHECK_DIR/Capture.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/CaptureChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Capture.swift" MIDI.swift -o "$BOUNCE_CHECK_DIR/capture-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/capture-library" "$BOUNCE_CHECK_DIR/capture-checks"
python3 - "$BOUNCE_CHECK_DIR/Recovery.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/RecoveryChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Recovery.swift" MIDI.swift -o "$BOUNCE_CHECK_DIR/recovery-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
mkdir -p "$BOUNCE_CHECK_DIR/recovery-library"
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/recovery-library" "$BOUNCE_CHECK_DIR/recovery-checks"
fi
if [[ -z "${LOOPSTUDIO_CI:-}" ]]; then  # needs the real sound banks, audio hardware or a GUI session; skipped in CI
# The whole app, with the test's scene in place of BounceApp's @main.
python3 - "$BOUNCE_CHECK_DIR/Window.swift" <<'PY'
from pathlib import Path
import sys
source=Path('Bounce.swift').read_text()
assert source.count('@main struct BounceApp')==1
Path(sys.argv[1]).write_text(source.replace('@main struct BounceApp','struct BounceApp'))
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Window.swift" MIDI.swift tests/WindowCloseChecks.swift -o "$BOUNCE_CHECK_DIR/window-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
for stage in midi microphone count-in sheets quit after-quit; do
 library="$BOUNCE_CHECK_DIR/window-library-$stage"; [ "$stage" = after-quit ] && library="$BOUNCE_CHECK_DIR/window-library-quit"
 mkdir -p "$library"
 WINDOW_STAGE=$stage BOUNCE_DATA_DIR="$library" "$BOUNCE_CHECK_DIR/window-checks"
done
fi
