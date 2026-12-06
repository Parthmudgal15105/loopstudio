#!/bin/zsh
set -eu
cd "$(dirname "$0")"
BOUNCE_SOUND_TMP=$(mktemp -d /tmp/bounce-sounds.XXXXXX)
trap 'rm -rf "$BOUNCE_SOUND_TMP"' EXIT
mkdir -p Sounds

verify() {
  local actual
  actual=$(shasum -a 256 "$1" | cut -d ' ' -f 1)
  [[ "$actual" == "$2" ]] || { print -u2 "Sound library checksum failed: $1"; exit 1; }
}
fetch() { curl --fail --location --retry 3 --connect-timeout 30 --output "$2" "$1"; }

if [[ ! -f Sounds/SalamanderGrandPiano.sf2 ]]; then
  fetch 'https://freepats.zenvoid.org/Piano/SalamanderGrandPiano/SalamanderGrandPiano-SF2-V3+20200602.tar.xz' "$BOUNCE_SOUND_TMP/grand.tar.xz"
  verify "$BOUNCE_SOUND_TMP/grand.tar.xz" 15edb061d7ba60d58332f72dba8f8ce40988048cc703f935e6320f37d650e213
  tar -xf "$BOUNCE_SOUND_TMP/grand.tar.xz" -C "$BOUNCE_SOUND_TMP" SalamanderGrandPiano-SF2-V3+20200602/SalamanderGrandPiano-V3+20200602.sf2
  mv "$BOUNCE_SOUND_TMP/SalamanderGrandPiano-SF2-V3+20200602/SalamanderGrandPiano-V3+20200602.sf2" Sounds/SalamanderGrandPiano.sf2
fi
if [[ ! -f Sounds/UprightPianoKW.sf2 ]]; then
  fetch 'https://freepats.zenvoid.org/Piano/UprightPianoKW/UprightPianoKW-SF2-20220221.7z' "$BOUNCE_SOUND_TMP/upright.7z"
  verify "$BOUNCE_SOUND_TMP/upright.7z" 17c084c6e4205233dc49b34e4bc44a9b2d7c7a2c02b04729ecda77079b07c826
  tar -xf "$BOUNCE_SOUND_TMP/upright.7z" -C "$BOUNCE_SOUND_TMP" UprightPianoKW-SF2-20220221/UprightPianoKW-20220221.sf2
  mv "$BOUNCE_SOUND_TMP/UprightPianoKW-SF2-20220221/UprightPianoKW-20220221.sf2" Sounds/UprightPianoKW.sf2
fi
if [[ ! -f Sounds/MuseScore_General.sf2 ]]; then
  fetch 'https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General.sf2' "$BOUNCE_SOUND_TMP/general.sf2"
  verify "$BOUNCE_SOUND_TMP/general.sf2" ee51d2c4b1525e70f19a45909c4fd7a2e26d91d115fa89dbf5a6bc413d8b9bf3
  mv "$BOUNCE_SOUND_TMP/general.sf2" Sounds/MuseScore_General.sf2
fi
(cd Sounds && shasum -a 256 -c SHA256SUMS)
print 'Bounce sounds are ready. Run ./build.sh to include them in the app.'
