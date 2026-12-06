# Bounce sound credits

Bounce bundles these free sampled instruments unchanged. The main sound menu is deliberately limited to eight choices: Grand Piano, Warm Upright, Electric Piano, Acoustic Guitar, Clean Guitar, Warm Bass, Strings, and Soft Pad.

These sound banks are not part of Bounce's license. Each is provided under its own license, below, and nothing in the App Store license agreement limits your rights under those licenses.

## Salamander Grand Piano

Original instrument and samples: **Alexander Holm**, Yamaha C5. SF2 assembly by **Roberto** for FreePats, version V3+20200602.

Source: https://freepats.zenvoid.org/Piano/acoustic-grand-piano.html

License: **Creative Commons Attribution 3.0 Unported**: https://creativecommons.org/licenses/by/3.0/

This is the FreePats SF2 edition, renamed `SalamanderGrandPiano.sf2` without changing its contents. The SF2 edition omits some release-noise and resonance features of the original SFZ instrument. Bounce uses Apple's sampler and adds its own optional reverb.

When publishing audio made with this piano, include a credit such as:

> Piano samples: Salamander Grand Piano by Alexander Holm (CC BY 3.0), SF2 edition from FreePats.

The upstream readme is included in `SalamanderGrandPiano-Readme.txt`.

## Upright Piano KW

Recorded by **Gonzalo and Roberto**, with support from **Inma Martínez de Miguel and Claudia Marín Martínez**. Edited and assembled by Roberto for FreePats. Version 20220221.

Source: https://freepats.zenvoid.org/Piano/acoustic-grand-piano.html

License: **CC0 1.0 public domain dedication**: https://creativecommons.org/publicdomain/zero/1.0/

The SoundFont is unchanged and renamed `UprightPianoKW.sf2`. Upstream notices and license are included in `UprightPianoKW-Readme.txt` and `UprightPianoKW-CC0.txt`.

## MuseScore General

Version 0.2, 13 May 2020. Based on FluidR3 by **Frank Wen**, mono conversion by **Michael Cowgill**, and adaptation by **S. Christian Collins**, with additional contributors credited in the upstream files.

Source: https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/

License: **MIT**. The SoundFont is unchanged. The complete license, readme, and sample sources are included as `MuseScore_General_License.md`, `MuseScore_General_Readme.md`, and `MuseScore_General_Sample_Sources.csv`.

Bounce uses six presets from this bank: electric piano (GM program 5), nylon guitar (25), clean electric guitar (28), finger bass (34), strings (49), and warm pad (90). These are the human-facing, one-based General MIDI program numbers.

## Reproducing this library

Run `./fetch-sounds.sh` from the Bounce source folder. It downloads the pinned upstream editions, checks their SHA-256 hashes, and installs the banks locally. Binary sound banks are excluded from Git. `./build.sh` bundles them with these notices, so the installed app works offline.

These are free sampled instruments played inside Bounce. For a different Logic instrument, import the exported `.mid` file into a Logic software instrument track and choose its sound there.
