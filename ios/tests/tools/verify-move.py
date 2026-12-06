#!/usr/bin/env python3
"""Check that every removed Bounce.swift line moved unchanged into Mac extensions."""
from collections import Counter
from pathlib import Path
import subprocess
import sys

diff = subprocess.check_output(['git', 'diff', '--unified=0', '--', 'Bounce.swift'], text=True)
removed = Counter(line[1:] for line in diff.splitlines() if line.startswith('-') and not line.startswith('---'))
mac_files = sorted(Path('Mac').glob('*.swift'))
if not mac_files:
    sys.exit('FAIL: no Mac extensions found')
new = Counter(line for path in mac_files for line in path.read_text().splitlines())
allowed = {'extension Studio {', '}', 'import SwiftUI', 'import AVFoundation', 'import UniformTypeIdentifiers', 'import CoreAudio', 'import AudioUnit', ''}
missing = removed - new
extra = new - removed
unexpected = {line: count for line, count in extra.items() if line not in allowed}
if missing or unexpected:
    print(f'FAIL: {sum(missing.values())} removed lines missing; {sum(unexpected.values())} unexpected new lines')
    for label, entries in [('missing', missing), ('unexpected', unexpected)]:
        for line, count in entries.items():
            print(f'{label} ({count}): {line}')
    sys.exit(1)
print(f'PASS: {sum(removed.values())} removed Studio lines found verbatim in {len(mac_files)} Mac extensions; only extension wrappers/imports added')
