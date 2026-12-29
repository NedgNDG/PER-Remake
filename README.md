# Playman Extreme Running Remake (Godot 4.8) — v1.0.0

Кроссплатформенный ремейк **Playman Extreme Running** на базе **Godot 4.8** (Windows x86_64 и Android) по схеме **BYOJ (Bring Your Own JAR)**: все оригинальные спрайты, уровни, таблицы, музыка и звуки распаковываются напрямую из вашей легальной копии J2ME-игры.

> **Важно:** в репозитории, архиве и установщике **нет** защищённых авторским правом ресурсов оригинальной игры (спрайтов, уровней, аудио, иконки и ключей подписи).

---

## Автономный установщик `PlaymanExtremeRunningRemake_Installer.exe` (рекомендуется)

Один файл для Windows — **НЕ требует Godot, Android SDK, JDK, FFmpeg или Python**.

1. Запустите `PlaymanExtremeRunningRemake_Installer.exe`.
2. Укажите ваш `.jar` **Playman Extreme Running** (`240×320`, **НЕ для Nokia**, любой язык).
3. Отметьте галочками, что собрать: **Windows (`.exe`, 64-bit)**, **Android (`.apk`, готовый к установке)** или оба варианта.
4. Выберите папку и нажмите **«Собрать игру»**.

Внутри установщика:
- чистые (без игровых ресурсов) оболочки Godot 4.8 для Windows и Android;
- распаковщик спрайтов, таблиц, сцен и 12 районов;
- синтезатор 17 MIDI-треков → OGG Vorbis (через встроенный в Windows `gm.dls` и `libsndfile`, с резервным синтезатором);
- патчер иконки и сборщик Godot PCK v4 для Windows;
- zipalign + подписант **APK Signature Scheme v1 + v2** для Android (7.0–17+).

Консольный режим установщика:
```bat
PlaymanExtremeRunningRemake_Installer.exe --cli --jar "playman_240x320.jar" --targets both --out ".\Game"
PlaymanExtremeRunningRemake_Installer.exe --validate-only --jar "playman_240x320.jar"
```

---

## Какой JAR подходит

- **Требуется:** оригинальный `.jar` **Playman Extreme Running**, разрешение **240×320**, **НЕ версия для Nokia** (стандартная MIDP-2.0 / Sony Ericsson сборка).
- **Локализация:** **любая** (RU, EN, Multi5, DE, FR и др.) — файл `l` из JAR не проверяется по хешу, а в ремейке используются внешние JSON-локализации `assets/locales/`.
- **Не подходят:**
  - версии для **Nokia** (определяются по заголовкам манифеста и структуре ресурсов);
  - версия **480×800 (X1i)**;
  - версии **176×220**, **128×160**, урезанные по звуку (не 17 MIDI-треков) или повреждённые JAR-файлы.

---

## Сборка из исходников (для разработчиков)

| Компонент | Windows (`.exe`) | Android (`.apk`) |
|---|---|---|
| **Python 3.10+** (`tkinter` встроен) | Да | Да |
| **Godot 4.8.stable** + Export Templates `4.8.stable` | Да | Да |
| **JDK 21** (`javac`, `java`, `keytool`) — для рендера MIDI → WAV и подписи APK | Да | Да |
| **FFmpeg** (в `PATH` или пакет `imageio-ffmpeg`) — для кодирования WAV → OGG | Да | Да |
| **Android SDK** (`build-tools` с `apksigner` + `platforms/android-36`) | Нет | Да |

- Пересобрать сам автономный установщик: `python tools/build_standalone_installer.py`
- Классический сборщик из исходников (GUI): `Build_Playman_Remake.bat` / `./Build_Playman_Remake.sh`

---

## Консольная сборка (CLI)

```bash
# Собрать Windows и Android:
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets both --out "./builds"

# Только Windows:
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets windows --out "./builds/windows"

# Только Android (своим ключом):
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets android --out "./builds/android" \
  --keystore "/path/to/release.jks" --ks-alias myalias --ks-pass mypass

# Только проверить совместимость JAR:
python tools/playman_builder.py --validate-only --jar "/path/to/playman_240x320.jar"
```

---

## Готовые файлы

- **Windows:** `<out_dir>/PlaymanExtremeRunningRemake.exe` (x86_64, `.pck` встроен).
- **Android:** `<out_dir>/PlaymanExtremeRunningRemake.apk` (`com.playman.extremerunning.godot`, ABIs: `arm64-v8a`, `armeabi-v7a`, `x86_64`, подписанный v2/v3).
  - Если `export_presets.cfg` с существующим ключом уже настроен, сборщик сохраняет его.
  - Иначе автоматически создаётся локальный релизный ключ `.local_keystore/playman_remake.jks`.

---

## English Summary

**Playman Extreme Running Remake (v1.0.0)** is a Godot 4.8 **BYOJ (Bring Your Own JAR)** remake.
Supply any localization of the **non-Nokia 240×320** `Playman Extreme Running` J2ME `.jar` (Nokia builds, 480×800 X1i, and cut-audio/other resolutions are rejected automatically).
Run `Build_Playman_Remake.bat` (Windows) or `./Build_Playman_Remake.sh` (Linux/macOS) to open the GUI builder, pick **Windows (.exe)** and/or **Android (.apk)**, and compile straight from your JAR.
No copyrighted assets, icons, or release keystores are bundled in Git or the BYOJ archive.
