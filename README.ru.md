[English](README.md) | **Русский**

# Playman Extreme Running Remake (Godot 4.8) — v1.0.0

Кроссплатформенный ремейк **Playman Extreme Running** на базе **Godot 4.8** для **Windows (x86_64)** и **Android**, работающий по схеме **BYOJ (Bring Your Own JAR)**: все оригинальные спрайты, уровни, таблицы анимаций, сцены, музыка и звуки извлекаются локально из вашей легальной копии J2ME-игры.

> **Важно (правовой статус):** В репозитории находятся **только исходный код и скрипты сборки**. В Git и в GitHub Releases **нет** защищённых авторским правом ресурсов оригинальной игры (спрайтов, уровней, аудио, иконок и ключей подписи) и **нет** готовых собранных файлов игры (`.exe` / `.apk`). В GitHub Releases публикуется только чистый автономный установщик (`PlaymanExtremeRunningRemake_Installer.exe`), который собирает игру локально из вашего `.jar`.

---

## Основные возможности

- **Аутентичная физика на 144 состояния** из оригинального `GameEngine.java` с плавной интерполяцией позиций и поз на **60–240 FPS**.
- **Полный объём контента:** все **12 районов**, **45 миссий**, **10 персонажей**, непрерывное начисление очков при подъёме по стене/лестнице/шесту с живым счётчиком в HUD и оригинальными множителями `FLOW`.
- **Локальный мультиплеер (2–8 игроков)** с вводом имён, выбором персонажей, фильтром миссий и таблицами результатов на 3 вкладки (Время / Очки / Итог).
- **Оригинальная подача:** 13-секундное вступление (отключается в настройках), пролёты камеры в диалогах, обзор трассы в «Забеге», стрелки-подсказки и точный хитбокс знака финиша.
- **Современное управление:** клавиатура, геймпад и **4 раскладки сенсорного управления** (`buttons`, `left_handed`, `dpad`, `swipes`) с настройкой размера/прозрачности и поддержкой кнопки «Назад» на Android.
- **Надёжные сохранения и призраки:** атомарная запись прогресса, настроек, открытых районов и призраков лучших забегов (`saves.json` / `ghosts.json`) + экспорт/импорт резервных копий JSON.
- **Внешние JSON-локализации:** `en` и `ru` (`assets/locales/`), независимо от языка самого JAR-файла.
- **Отдельный Package ID на Android:** `com.playman.extremerunning.godot` — устанавливается рядом с классической Java-версией.

---

## Способ 1: Быстрая сборка через автономный установщик (рекомендуется)

**Не требуются** Godot, Android SDK, Java (JDK), FFmpeg или Python.

1. Скачайте **`PlaymanExtremeRunningRemake_Installer.exe`** (и при желании `SHA256SUMS.txt`) из раздела [**GitHub Releases**](../../releases).
2. Запустите `PlaymanExtremeRunningRemake_Installer.exe`.
3. Укажите ваш легальный `.jar` **Playman Extreme Running** (`240×320`, **НЕ для Nokia**, любой язык).
4. Отметьте, что собрать — **Windows (`.exe`, 64-bit)**, **Android (`.apk`, готовый к установке)** или оба варианта — выберите папку и нажмите **«Собрать игру»**.

### Что работает локально внутри установщика
- Чистые (без игровых ресурсов) оболочки Godot 4.8 для Windows и Android.
- Встроенный распаковщик спрайт-атласов, таблиц физики/анимаций, сцен `k0..k13` и 12 районов.
- **FluidSynth v2.6.4** + системный Windows-банк `gm.dls` для синтеза 17 MIDI-треков → OGG Vorbis (с точными циклами и резервным NumPy-синтезатором).
- Сборщик **Godot 4.8 PCK v4** и патчер PE-иконки для Windows.
- Инжектор ресурсов, zipalign и подписант **APK Signature Scheme v1 + v2** для Android (7.0–17+).

### Консольный режим установщика (CLI)
```bat
PlaymanExtremeRunningRemake_Installer.exe --cli --jar "playman_240x320.jar" --targets both --out ".\Game"
PlaymanExtremeRunningRemake_Installer.exe --validate-only --jar "playman_240x320.jar"
```

---

## Какие JAR-файлы подходят

| Версия | Поддерживается? | Примечание |
|---|---|---|
| **240×320, не Nokia** (стандартный MIDP-2.0 / Sony Ericsson) | **Да** | **Любой язык** (RU, EN, Multi5, DE, FR и др.) — файл `l` игнорируется, используются внешние JSON-локализации |
| Версии для **Nokia** | **Нет** | Отклоняются по заголовкам `MANIFEST.MF` и структуре ресурсов |
| **480×800 (X1i)** | **Нет** | Другая структура ресурсов |
| **176×220**, **128×160**, урезанный звук или битый JAR | **Нет** | Требуются 1080 слотов спрайтов, 113 палитр и 17 треков `MThd` |

---

## Способ 2: Самостоятельная сборка игры из исходников

Поддерживаются **Windows**, **Linux** и **macOS**.

### Что понадобится

| Компонент | Нужен для Windows `.exe` | Нужен для Android `.apk` | Где взять / примечания |
|---|---|---|---|
| **Python 3.10+** (с `tkinter` для GUI) | Да | Да | [python.org](https://www.python.org/downloads/) |
| **Godot 4.8.stable** + **Export Templates `4.8.stable`** | Да | Да | [godotengine/godot `4.8-stable`](https://github.com/godotengine/godot/releases/tag/4.8-stable) (обычная версия / GDScript, **не** .NET/Mono) |
| **JDK 21** (`javac`, `java`, `keytool`) | Да | Да | [Adoptium Temurin 21](https://adoptium.net/) — для рендера MIDI → WAV и ключа/подписи APK |
| **FFmpeg** (в `PATH` или `pip install imageio-ffmpeg`) | Да | Да | Кодирование WAV-треков в OGG Vorbis |
| **Android SDK** (`build-tools` с `apksigner` + `platforms/android-36`) | Нет | Да | Устанавливается через Android Studio или `sdkmanager`; укажите `ANDROID_HOME` |

> **Совет для Android-экспорта на Windows:** Убедитесь, что `JAVA_HOME` указывает именно на **JDK 21** (и `%JAVA_HOME%\bin` стоит в начале `PATH`), так как более новые версии JDK могут вызывать ошибки при сборке/подписи APK в Godot 4.8.

### Графический сборщик (GUI)
- **Windows:** запустите `Build_Playman_Remake.bat`
- **Linux / macOS:** запустите `./Build_Playman_Remake.sh`

### Консольный сборщик (CLI)
```bash
# Собрать Windows и Android:
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets both --out "./builds"

# Только Windows:
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets windows --out "./builds/windows"

# Только Android (со своим ключом подписи):
python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets android --out "./builds/android" \
  --keystore "/path/to/release.jks" --ks-alias myalias --ks-pass mypass

# Только проверить совместимость JAR:
python tools/playman_builder.py --validate-only --jar "/path/to/playman_240x320.jar"
```

### Открытие проекта в редакторе Godot 4.8
1. Один раз запустите сборщик (`python tools/playman_builder.py --cli --jar "/path/to/playman_240x320.jar" --targets windows --out "./builds/windows"`), чтобы распаковать `assets/raw_extracted/`, `assets/audio/` и `assets/icon.*`.
2. Откройте `project.godot` в **Godot 4.8.stable**.

### Выходные файлы и подпись
- **Windows:** `<out_dir>/PlaymanExtremeRunningRemake.exe` (x86_64, `.pck` встроен).
- **Android:** `<out_dir>/PlaymanExtremeRunningRemake.apk` (`com.playman.extremerunning.godot`, архитектуры: `arm64-v8a`, `armeabi-v7a`, `x86_64`).
  - Если `export_presets.cfg` уже настроен на существующий ключ, он сохраняется.
  - Иначе автоматически создаётся локальный ключ `.local_keystore/playman_remake.jks`.

---

## Способ 3: Собрать сам автономный установщик (Windows x64)

Нужно то же окружение, что и в Способе 2 (Godot 4.8.stable + Export Templates, JDK 21, Android SDK), **без FFmpeg**, плюс Python-зависимости:

```bash
pip install numpy soundfile cryptography pyinstaller
python tools/build_standalone_installer.py --ci
```

Скрипт:
1. Генерирует оригинальную векторную иконку-бейдж без ассетов из оригинала.
2. Экспортирует чистые оболочки Godot 4.8 для Windows и Android (с временным одноразовым ключом) и проверяет, что внутри **0** защищённых ресурсов.
3. Скачивает **FluidSynth v2.6.4** (`fluidsynth.exe`, `libfluidsynth-3.dll`, `sndfile.dll`).
4. Упаковывает всё в `builds/installer/PlaymanExtremeRunningRemake_Installer.exe`.

> **Автосборка релизов:** при пуше тега `v*` запускается [`.github/workflows/release-installer.yml`](.github/workflows/release-installer.yml) на `windows-latest`, проводит clean-room аудит, собирает `PlaymanExtremeRunningRemake_Installer.exe`, считает `SHA256SUMS.txt` и выкладывает оба файла в GitHub Releases.

---

## Управление и сохранения

| Действие | Клавиатура |
|---|---|
| Движение / трюки / меню | `WASD` или стрелки |
| Подтвердить / пропустить интро и обзор трассы | `Enter` / `Space` / клик |
| Пауза / назад | `Esc` или `P` |
| Начать уровень заново | `R` |
| Масштаб камеры | `Z` |
| Время суток | `T` |
| Полный экран | `F11` |
| Отладка FPS и коллизий | `F3` |

- **Сохранения на Windows:** `%APPDATA%\Godot\app_userdata\Playman Extreme Running Remake\saves.json` и `ghosts.json`
- **Сохранения на Android:** `user://saves.json` и `user://ghosts.json`
- **Резервные копии:** экспорт и импорт JSON доступны прямо в меню **Настройки**.

---

## Лицензии и авторы

- Код ремейка, сцены, локализации и скрипты сборки: **[MIT License](LICENSE)**.
- Оригинальная игра *Playman Extreme Running*, персонажи и торговые марки принадлежат **Mr.Goodliving Ltd. / RealNetworks, Inc.**
- Сторонние компоненты внутри автономного установщика: **Godot 4.8.stable** (MIT), **FluidSynth v2.6.4** (LGPL-2.1), **libsndfile** (LGPL-2.1), **NumPy** (BSD-3-Clause), **cryptography** (Apache-2.0 / BSD-3-Clause), **PyInstaller** (GPL-2.0 с исключением для загрузчика).
