#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
BOUNCE_CHECK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-core-checks.XXXXXX")
python3 - "$BOUNCE_CHECK_DIR/StudioCore.swift" <<'PYCORE'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0])
PYCORE
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/StudioCore.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift tests/SharedChecks.swift -o "$BOUNCE_CHECK_DIR/shared-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/shared-library" "$BOUNCE_CHECK_DIR/shared-checks"
# Export fixture comparison has its own isolated data directory.
BOUNCE_EXPORT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-export-checks.XXXXXX")
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/StudioCore.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift tests/ExportScenario.swift tests/ExportChecks.swift -o "$BOUNCE_EXPORT_DIR/export-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_EXPORT_DIR/library" "$BOUNCE_EXPORT_DIR/export-checks"
python3 - "$BOUNCE_CHECK_DIR/Core.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/CoreChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Core.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift -o "$BOUNCE_CHECK_DIR/checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/library" "$BOUNCE_CHECK_DIR/checks"
python3 - "$BOUNCE_CHECK_DIR/Library.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/LibraryChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Library.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift -o "$BOUNCE_CHECK_DIR/library-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/corrupt-library" "$BOUNCE_CHECK_DIR/library-checks"
if [[ -z "${LOOPSTUDIO_CI:-}" ]]; then  # needs the real sound banks, audio hardware or a GUI session; skipped in CI
python3 - "$BOUNCE_CHECK_DIR/MIDICore.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0])
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/MIDICore.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift tests/MIDIChecks.swift -o "$BOUNCE_CHECK_DIR/midi-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/midi-library" "$BOUNCE_CHECK_DIR/midi-checks"
fi
if [[ -z "${LOOPSTUDIO_CI:-}" ]]; then  # records from real audio inputs; skipped in CI
python3 - "$BOUNCE_CHECK_DIR/Capture.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/CaptureChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Capture.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift -o "$BOUNCE_CHECK_DIR/capture-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/capture-library" "$BOUNCE_CHECK_DIR/capture-checks"
python3 - "$BOUNCE_CHECK_DIR/Recovery.swift" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(Path('Bounce.swift').read_text().split('func clock(')[0]+Path('tests/RecoveryChecks.swift').read_text())
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Recovery.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift -o "$BOUNCE_CHECK_DIR/recovery-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
mkdir -p "$BOUNCE_CHECK_DIR/recovery-library"
BOUNCE_DATA_DIR="$BOUNCE_CHECK_DIR/recovery-library" "$BOUNCE_CHECK_DIR/recovery-checks"
fi
# iOS storage contract uses its own isolated data directory.
BOUNCE_IOS_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-store-checks.XXXXXX")
swiftc -parse-as-library Shared/*.swift iOS/LibraryStore.swift tests/iOSStoreChecks.swift -o "$BOUNCE_IOS_DIR/ios-store-checks" -framework AVFoundation
BOUNCE_DATA_DIR="$BOUNCE_IOS_DIR/library" "$BOUNCE_IOS_DIR/ios-store-checks"
# iOS layer mix and library contract in an isolated library.
BOUNCE_IOS_LAYER_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-layer-checks.XXXXXX")
CLANG_MODULE_CACHE_PATH="$BOUNCE_IOS_LAYER_DIR/module-cache" swiftc -parse-as-library Shared/*.swift iOS/LibraryStore.swift iOS/LayerMix.swift tests/iOSLayerChecks.swift -o "$BOUNCE_IOS_LAYER_DIR/ios-layer-checks" -framework AVFoundation
BOUNCE_DATA_DIR="$BOUNCE_IOS_LAYER_DIR/library" "$BOUNCE_IOS_LAYER_DIR/ios-layer-checks"
# iOS calibration contract in an isolated library.
BOUNCE_IOS_CALIBRATION_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-calibration-checks.XXXXXX")
swiftc -parse-as-library Shared/*.swift iOS/LibraryStore.swift iOS/Calibration.swift tests/iOSCalibrationChecks.swift -o "$BOUNCE_IOS_CALIBRATION_DIR/ios-calibration-checks" -framework AVFoundation -framework Accelerate
BOUNCE_DATA_DIR="$BOUNCE_IOS_CALIBRATION_DIR/library" "$BOUNCE_IOS_CALIBRATION_DIR/ios-calibration-checks"
# iOS overdub alignment contract in an isolated temporary directory.
BOUNCE_IOS_OVERDUB_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-overdub-checks.XXXXXX")
CLANG_MODULE_CACHE_PATH="$BOUNCE_IOS_OVERDUB_DIR/module-cache" swiftc -parse-as-library iOS/OverdubAlignment.swift tests/iOSOverdubChecks.swift -o "$BOUNCE_IOS_OVERDUB_DIR/ios-overdub-checks"
"$BOUNCE_IOS_OVERDUB_DIR/ios-overdub-checks"
# iOS single-take capture contract in an isolated library.
BOUNCE_IOS_CAPTURE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-capture-checks.XXXXXX")
swiftc -parse-as-library Shared/*.swift iOS/LibraryStore.swift iOS/TakeRecorder.swift tests/iOSCaptureChecks.swift -o "$BOUNCE_IOS_CAPTURE_DIR/ios-capture-checks" -framework AVFoundation
BOUNCE_DATA_DIR="$BOUNCE_IOS_CAPTURE_DIR/library" "$BOUNCE_IOS_CAPTURE_DIR/ios-capture-checks"
if [[ -z "${LOOPSTUDIO_CI:-}" ]]; then  # needs the real sound banks, audio hardware or a GUI session; skipped in CI
# The whole app, with the test's scene in place of BounceApp's @main.
python3 - "$BOUNCE_CHECK_DIR/Window.swift" <<'PY'
from pathlib import Path
import sys
source=Path('Bounce.swift').read_text()
assert source.count('@main struct BounceApp')==1
Path(sys.argv[1]).write_text(source.replace('@main struct BounceApp','struct BounceApp'))
PY
swiftc -parse-as-library "$BOUNCE_CHECK_DIR/Window.swift" MIDI.swift Mac/*.swift Shared/Models.swift Shared/MIDIData.swift Shared/TakeRecovery.swift Shared/MusicMath.swift Shared/StemWriter.swift tests/WindowCloseChecks.swift -o "$BOUNCE_CHECK_DIR/window-checks" -framework SwiftUI -framework AVFoundation -framework AppKit -framework CoreMIDI
for stage in midi microphone count-in sheets quit after-quit; do
 library="$BOUNCE_CHECK_DIR/window-library-$stage"; [ "$stage" = after-quit ] && library="$BOUNCE_CHECK_DIR/window-library-quit"
 mkdir -p "$library"
 WINDOW_STAGE=$stage BOUNCE_DATA_DIR="$library" "$BOUNCE_CHECK_DIR/window-checks"
done
fi
# iOS waveform reduction in its own isolated temporary directory.
BOUNCE_IOS_WAVEFORM_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-waveform-checks.XXXXXX")
swiftc -parse-as-library iOS/WaveformPeaks.swift tests/iOSWaveformChecks.swift -o "$BOUNCE_IOS_WAVEFORM_DIR/ios-waveform-checks"
"$BOUNCE_IOS_WAVEFORM_DIR/ios-waveform-checks"
# Portable iOS instrument model in its own isolated temporary directory.
BOUNCE_IOS_INSTRUMENT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-instrument-checks.XXXXXX")
swiftc -parse-as-library Shared/*.swift iOS/InstrumentModel.swift tests/iOSInstrumentChecks.swift -o "$BOUNCE_IOS_INSTRUMENT_DIR/ios-instrument-checks" -framework AVFoundation
"$BOUNCE_IOS_INSTRUMENT_DIR/ios-instrument-checks"
# Every iOS sound renders audible output from the bundled banks.
if [[ -z "${LOOPSTUDIO_CI:-}" ]]; then  # needs the real sound banks, audio hardware or a GUI session; skipped in CI
swiftc -parse-as-library Shared/*.swift iOS/InstrumentModel.swift tests/iOSSoundRenderChecks.swift -o "$BOUNCE_IOS_INSTRUMENT_DIR/ios-sound-render-checks" -framework AVFoundation
"$BOUNCE_IOS_INSTRUMENT_DIR/ios-sound-render-checks" Sounds
fi
# Files export/import on temporary folders.
BOUNCE_IOS_TRANSFER_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bounce-ios-transfer-checks.XXXXXX")
swiftc -parse-as-library Shared/*.swift iOS/LibraryStore.swift iOS/SketchTransfer.swift tests/iOSTransferChecks.swift -o "$BOUNCE_IOS_TRANSFER_DIR/ios-transfer-checks" -framework AVFoundation
mkdir -p "$BOUNCE_IOS_TRANSFER_DIR/data"
BOUNCE_DATA_DIR="$BOUNCE_IOS_TRANSFER_DIR/data" "$BOUNCE_IOS_TRANSFER_DIR/ios-transfer-checks"
