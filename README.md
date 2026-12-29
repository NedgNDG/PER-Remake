**English** | [Русский](README.ru.md)

# Playman Extreme Running Remake (Godot 4.8) — v1.0.0

A cross-platform **Godot 4.8** remake of **Playman Extreme Running** for **Windows (x86_64)** and **Android**, built around a strict **BYOJ (Bring Your Own JAR)** workflow. All original sprites, levels, animation tables, scenes, music, and sound effects are extracted locally from your own legal copy of the J2ME game.

> **Legal / Clean-Room Disclaimer:** This repository contains **source code and build tooling only**. No copyrighted assets from the original game (sprites, levels, audio, icons, or release keystores) and no prebuilt game `.exe` or `.apk` binaries are stored in Git or distributed on GitHub Releases. GitHub Releases distribute only the asset-free standalone installer (`PlaymanExtremeRunningRemake_Installer.exe`), which compiles the game locally from your `.jar`.

---

## Features

- **Authentic 144-state parkour physics** faithfully ported from the original `GameEngine.java`, with smooth **60–240 FPS** position and pose interpolation.
- **Full content parity:** all **12 districts**, **45 missions**, **10 characters**, continuous wall/ladder/pole scoring with live HUD counter, and authentic `FLOW` multiplier tiers.
- **Local multiplayer (2–8 players)** with custom names, character picker, mission filter, and 3-tab results tables (Time / Score / Overall).
- **Original presentation:** 13-second startup intro (toggleable in Options), dialogue camera pans, course preview flythrough in Sprint, hint arrows, and exact finish-sign hitbox.
- **Modern controls:** keyboard, gamepad, and **4 redesigned touch layouts** (`buttons`, `left_handed`, `dpad`, `swipes`) with scale/opacity sliders and Android Back-button handling.
- **Persistent atomic saves & ghosts:** records, settings, unlocked districts, and best-run ghosts saved to disk (`saves.json` / `ghosts.json`), plus JSON backup export/import.
- **External JSON locales:** `en` and `ru` out of the box (`assets/locales/`), decoupled from the JAR's language file.
- **Coexists with the classic Java port:** Android package ID is `com.playman.extremerunning.godot`.

---

## Option 1: Quick Build via Standalone Installer (Recommended)

No **Godot**, **Android SDK**, **Java (JDK)**, **FFmpeg**, or **Python** required.

1. Download **`PlaymanExtremeRunningRemake_Installer.exe`** (and optional `SHA256SUMS.txt`) from [**GitHub Releases**](../../releases).
2. Run `PlaymanExtremeRunningRemake_Installer.exe`.
3. Select your legal **Playman Extreme Running** `.jar` (`240×320`, **non-Nokia**, any localization).
4. Check the target(s) you want — **Windows (`.exe`, 64-bit)**, **Android (`.apk`, ready to install)**, or both — pick an output folder, and click **Build Game**.

### What Runs Locally Inside the Installer
- Clean-room (asset-free) Godot 4.8 Windows & Android engine shells.
- Pure-Python extractor for sprite atlases, physics/animation tables, `k`-scenes, and 12 districts.
- **FluidSynth v2.6.4** + Windows built-in `gm.dls` MIDI → OGG Vorbis synthesizer (17 tracks, exact loop durations, with NumPy fallback).
- Godot 4.8 **PCK v4** merger and Win32 PE icon patcher for Windows.
- APK injector, zipaligner, and pure-Python **APK Signature Scheme v1 + v2** signer for Android (7.0–17+).

### Installer CLI Mode
```bat
PlaymanExtremeRunningRemake_Installer.exe --cli --jar "playman_240x320.jar" --targets both --out ".\Game"
PlaymanExtremeRunningRemake_Installer.exe --validate-only --jar "playman_240x320.jar"
```

---

## Supported JAR Editions

| Edition | Supported? | Notes |
|---|---|---|
| **240×320 non-Nokia** (standard MIDP-2.0 / Sony Ericsson) | **Yes** | **Any language** (EN, RU, Multi5, DE, FR, etc.) — `l` is ignored because external JSON locales are used |
| **Nokia** editions | **No** | Rejected by `MANIFEST.MF` / resource structure check |
| **480×800 (X1i)** | **No** | Different resource layout |
| **176×220**, **128×160**, cut-audio, or corrupt JARs | **No** | Must contain 1080 sprite slots, 113 palettes, and 17 `MThd` MIDI tracks |

---

## Option 2: Build the Game Yourself from Source

Works on **Windows**, **Linux**, and **macOS**.

### Prerequisites

| Tool | Required for Windows `.exe` | Required for Android `.apk` | Download / Notes |
|---|---|---|---|
| **Python 3.10+** (with `tkinter` for GUI) | Yes | Yes | [python.org](https://www.python.org/downloads/) |
| **Godot 4.8.stable** + **Export Templates `4.8.stable`** | Yes | Yes | [godotengine/godot `4.8-stable`](https://github.com/godotengine/godot/releases/tag/4.8-stable) (Standard / GDScript edition, **not** .NET/Mono) |
| **JDK 21** (`javac`, `java`, `keytool`) | Yes | Yes | [Adoptium Temurin 21](https://adoptium.net/) — used for MIDI → WAV rendering and APK keystore/signing |
| **FFmpeg** (in `PATH` or `pip install imageio-ffmpeg`) | Yes | Yes | Encodes rendered WAV tracks to OGG Vorbis |
| **Android SDK** (`build-tools` with `apksigner` + `platforms/android-36`) | No | Yes | Install via Android Studio or `sdkmanager`, and set `ANDROID_HOME` |

> **Tip for Android exports on Windows:** Make sure `JAVA_HOME` points to **JDK 21** (and `%JAVA_HOME%\bin` is first on `PATH`), as newer JDK versions can fail Godot 4.8's Gradle/apksigner tooling.

### GUI Builder
- **Windows:** double-click `Build_Playman_Remake.bat`
- **Linux / macOS:** run `./Build_Playman_Remake.sh`

### CLI Builder
```bash
# Build both Windows and Android:
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets both --out "./builds"

# Windows only:
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets windows --out "./builds/windows"

# Android only (with a custom keystore):
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets android --out "./builds/android" \
  --keystore "/path/to/release.jks" --ks-alias myalias --ks-pass mypass

# Validate JAR compatibility without building:
python tools/playman_builder.py --validate-only --jar "/path/to/playman_240x320.jar"
```

### Opening in Godot 4.8 Editor
1. Run `python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets windows --out "./builds/windows"` once (this extracts `assets/raw_extracted/`, `assets/audio/`, and `assets/icon.*`).
2. Open `project.godot` in **Godot 4.8.stable**.

### Output Files & Signing
- **Windows:** `<out_dir>/PlaymanExtremeRunningRemake.exe` (x86_64, embedded `.pck`).
- **Android:** `<out_dir>/PlaymanExtremeRunningRemake.apk` (`com.playman.extremerunning.godot`, ABIs: `arm64-v8a`, `armeabi-v7a`, `x86_64`).
  - If `export_presets.cfg` already references a valid local keystore, it is preserved.
  - Otherwise, a local release keystore is generated automatically at `.local_keystore/playman_remake.jks`.

---

## Option 3: Build the Standalone Installer Yourself (Windows x64)

You need the same prerequisites as Option 2 (Godot 4.8.stable + Export Templates, JDK 21, Android SDK), **minus FFmpeg**, plus Python packages:

```bash
pip install numpy soundfile cryptography pyinstaller
python tools/build_standalone_installer.py --ci
```

The script:
1. Generates an original, copyright-free geometric badge icon for the installer.
2. Exports clean-room, asset-free Godot 4.8 Windows and Android shells (using a temporary throwaway keystore for the template export) and audits them for **0** copyrighted assets.
3. Downloads **FluidSynth v2.6.4** (`fluidsynth.exe`, `libfluidsynth-3.dll`, `sndfile.dll`).
4. Packages everything into `builds/installer/PlaymanExtremeRunningRemake_Installer.exe`.

> **CI / GitHub Releases:** Pushing a `v*` tag automatically runs [`.github/workflows/release-installer.yml`](.github/workflows/release-installer.yml) on `windows-latest`, performs a clean-room audit, builds `PlaymanExtremeRunningRemake_Installer.exe`, generates `SHA256SUMS.txt`, and publishes both to GitHub Releases.

---

## Controls & Save Data

| Action | Keyboard |
|---|---|
| Move / Tricks / Menus | `WASD` or Arrow keys |
| Confirm / Skip intro / Course tour | `Enter` / `Space` / Click |
| Pause / Back | `Esc` or `P` |
| Retry mission | `R` |
| Cycle camera zoom | `Z` |
| Cycle time of day | `T` |
| Toggle fullscreen | `F11` |
| Debug FPS & collision overlay | `F3` |

- **Windows saves:** `%APPDATA%\Godot\app_userdata\Playman Extreme Running Remake\saves.json` and `ghosts.json`
- **Android saves:** app-private `user://saves.json` and `user://ghosts.json`
- **Backup:** export/import JSON directly from **Options**.

---

## Licenses & Credits

- Remake code, scenes, locales, and build scripts: **[MIT License](LICENSE)**.
- Original *Playman Extreme Running* game IP, characters, and assets belong to **Mr.Goodliving Ltd. / RealNetworks, Inc.**
- Bundled third-party components in the standalone installer: **Godot 4.8.stable** (MIT), **FluidSynth v2.6.4** (LGPL-2.1), **libsndfile** (LGPL-2.1), **NumPy** (BSD-3-Clause), **cryptography** (Apache-2.0 / BSD-3-Clause), **PyInstaller** (GPL-2.0 with bootloader exception).
