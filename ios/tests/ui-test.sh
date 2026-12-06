#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
destination=${1:-"iPhone 15"}
if [[ $destination =~ ^[0-9A-Fa-f-]{20,}$ ]]; then
  target="platform=iOS,id=$destination"
  provisioning=(-allowProvisioningUpdates)
else
  target="platform=iOS Simulator,name=$destination"
  provisioning=()
fi
stamp=$(date +%Y%m%d-%H%M%S)
work=$(mktemp -d)
artifacts="tests/ui-artifacts/$stamp"
mkdir -p "$artifacts"
result="$work/LoopStudio.xcresult"
log="$artifacts/xcodebuild.log"
status=0
xcodebuild build-for-testing -project Bounce.xcodeproj -scheme 'LoopStudio iOS' -configuration Debug -destination "$target" -derivedDataPath "$work/DerivedData" ${provisioning[@]+"${provisioning[@]}"} >"$log" 2>&1 || status=$?
if (( status == 0 )); then
  xcodebuild test-without-building -project Bounce.xcodeproj -scheme 'LoopStudio iOS' -configuration Debug -destination "$target" -derivedDataPath "$work/DerivedData" -resultBundlePath "$result" ${provisioning[@]+"${provisioning[@]}"} >>"$log" 2>&1 || status=$?
fi
if [[ -d $result ]]; then
  xcrun xcresulttool export attachments --path "$result" --output-path "$artifacts/attachments" >>"$log" 2>&1 || true
  xcrun xcresulttool get test-results tests --path "$result" --format json >"$artifacts/results.json" 2>>"$log" || true
fi
python3 - "$artifacts/results.json" <<'PY'
import json,sys,pathlib
p=pathlib.Path(sys.argv[1])
if not p.exists():
 print('No test result summary; see xcodebuild.log')
 raise SystemExit
try: data=json.loads(p.read_text())
except Exception: print('Could not parse test results; see xcodebuild.log'); raise SystemExit
def walk(value):
 if isinstance(value,dict):
  if 'testIdentifier' in value and 'result' in value:
   print(f"{value['result']}: {value['testIdentifier']}")
  for child in value.values(): walk(child)
 elif isinstance(value,list):
  for child in value: walk(child)
walk(data)
PY
if (( status == 0 )); then echo "PASS: UI tests ($artifacts)"; else echo "FAIL: UI tests ($artifacts)"; fi
exit "$status"
