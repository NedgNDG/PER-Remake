#!/usr/bin/env python3
"""
Playman Extreme Running Remake — BYOJ (Bring Your Own JAR) Builder (GUI + CLI).

Validates a non-Nokia 240x320 Playman Extreme Running JAR (any localization),
extracts all original sprites/tables/scenes/levels/audio directly from it,
generates icons, and compiles Windows (.exe) and/or Android (.apk) builds
using Godot 4.8.

Pure Python 3 stdlib (+ tkinter for GUI).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = SCRIPT_DIR.parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from extract_from_jar import validate_jar  # noqa: E402

EXE_NAME = "PlaymanExtremeRunningRemake.exe"
APK_NAME = "PlaymanExtremeRunningRemake.apk"
MIN_OUTPUT_BYTES = 10 * 1024 * 1024  # 10 MB sanity floor
LOCAL_KS_DIR = ".local_keystore"
LOCAL_KS_FILE = "playman_remake.jks"
LOCAL_KS_ALIAS = "playman_remake"
LOCAL_KS_PASS = "playman_remake_local"
DEFAULT_KEYTOOL_DNAME = "CN=Playman Extreme Running Remake, O=Community Build, C=US"
GODOT_VERSION_TAG = "4.8.stable"


# ---------------------------------------------------------------------------
# Helpers & environment detection
# ---------------------------------------------------------------------------

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def _exe_suffix() -> str:
    return ".exe" if os.name == "nt" else ""


def find_godot(override: Optional[str] = None) -> Optional[Path]:
    candidates: List[Path] = []
    if override:
        candidates.append(Path(override))
    env_bin = os.environ.get("GODOT_BIN")
    if env_bin:
        candidates.append(Path(env_bin))

    if os.name == "nt":
        candidates.extend([
            Path(r"C:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"),
            Path(r"C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"),
            Path(r"C:\Program Files\Godot\Godot_v4.8-stable_win64.exe"),
            Path(r"C:\Program Files\Godot Engine\godot.windows.opt.tools.64.exe"),
        ])
        local = os.environ.get("LOCALAPPDATA")
        if local:
            lp = Path(local)
            candidates.extend(sorted(lp.glob("Godot*/Godot*.exe"), reverse=True))

    for name in ("godot", "godot4", "godot-4.8", "godot.windows.opt.tools.64"):
        w = shutil.which(name)
        if w:
            candidates.append(Path(w))

    for c in candidates:
        if c and c.is_file():
            return c.resolve()
    return None


def find_export_templates(godot_exe: Optional[Path]) -> Dict[str, Any]:
    dirs: List[Path] = []
    if godot_exe is not None:
        dirs.append(godot_exe.parent / "editor_data" / "export_templates" / GODOT_VERSION_TAG)
    appdata = os.environ.get("APPDATA")
    if appdata:
        dirs.append(Path(appdata) / "Godot" / "export_templates" / GODOT_VERSION_TAG)
    home = Path.home()
    dirs.append(home / ".local" / "share" / "godot" / "export_templates" / GODOT_VERSION_TAG)
    dirs.append(home / "Library" / "Application Support" / "Godot" / "export_templates" / GODOT_VERSION_TAG)

    for d in dirs:
        if d.is_dir():
            return {
                "dir": d,
                "windows": (d / "windows_release_x86_64.exe").is_file(),
                "android": (d / "android_release.apk").is_file(),
            }
    return {"dir": None, "windows": False, "android": False}


def _jdk_is_complete(jdk_root: Path) -> bool:
    sfx = _exe_suffix()
    b = jdk_root / "bin"
    return (b / f"javac{sfx}").is_file() and (b / f"java{sfx}").is_file() and (b / f"keytool{sfx}").is_file()


def find_jdk(override: Optional[str] = None) -> Optional[Path]:
    """Locate JDK installation, strongly preferring JDK 21 for Godot 4.8 Android compatibility."""
    if override:
        p = Path(override)
        if _jdk_is_complete(p):
            return p.resolve()
        if (p / ".." / "..").resolve().is_dir() and _jdk_is_complete(p.parent.parent):
            return p.parent.parent.resolve()
        return None

    jdk21_candidates: List[Path] = []
    other_candidates: List[Path] = []

    java_home = os.environ.get("JAVA_HOME")
    if java_home:
        jp = Path(java_home)
        if "21" in jp.name:
            jdk21_candidates.append(jp)
        else:
            other_candidates.append(jp)

    if os.name == "nt":
        java_root = Path(r"C:\Program Files\Java")
        if java_root.is_dir():
            j21 = sorted(java_root.glob("jdk-21*"), reverse=True)
            j_other = sorted([p for p in java_root.glob("jdk-*") if p not in j21], reverse=True)
            jdk21_candidates.extend(j21)
            other_candidates.extend(j_other)
        for root_name in (r"C:\Program Files\Eclipse Adoptium", r"C:\Program Files\Microsoft"):
            rp = Path(root_name)
            if rp.is_dir():
                j21 = sorted(rp.glob("jdk-21*"), reverse=True)
                j_other = sorted([p for p in rp.glob("jdk-*") if p not in j21], reverse=True)
                jdk21_candidates.extend(j21)
                other_candidates.extend(j_other)
    else:
        for rp in (Path("/usr/lib/jvm"), Path("/Library/Java/JavaVirtualMachines")):
            if rp.is_dir():
                for sub in sorted(rp.iterdir(), reverse=True):
                    cand = sub / "Contents" / "Home" if (sub / "Contents" / "Home").is_dir() else sub
                    if "21" in sub.name:
                        jdk21_candidates.append(cand)
                    else:
                        other_candidates.append(cand)

    for c in jdk21_candidates + other_candidates:
        if _jdk_is_complete(c):
            return c.resolve()

    jc = shutil.which("javac")
    if jc:
        root = Path(jc).resolve().parent.parent
        if _jdk_is_complete(root):
            return root
    return None


def find_ffmpeg(override: Optional[str] = None) -> Optional[Path]:
    if override:
        p = Path(override)
        return p.resolve() if p.is_file() else None
    w = shutil.which("ffmpeg")
    if w:
        return Path(w).resolve()
    try:
        import imageio_ffmpeg  # type: ignore

        exe = imageio_ffmpeg.get_ffmpeg_exe()
        if exe and Path(exe).is_file():
            return Path(exe).resolve()
    except Exception:
        pass
    if os.name == "nt":
        for p in (
            Path(r"C:\ffmpeg\bin\ffmpeg.exe"),
            Path(r"C:\Program Files\ffmpeg\bin\ffmpeg.exe"),
            Path(r"C:\Program Files (x86)\ffmpeg\bin\ffmpeg.exe"),
        ):
            if p.is_file():
                return p.resolve()
    return None


def _parse_version_tuple(name: str) -> Tuple[int, ...]:
    nums = re.findall(r"\d+", name)
    return tuple(int(n) for n in nums) if nums else (0,)


def find_apksigner(sdk_dir: Optional[Path]) -> Optional[Path]:
    if not sdk_dir or not sdk_dir.is_dir():
        return None
    bt_dir = sdk_dir / "build-tools"
    if not bt_dir.is_dir():
        return None
    signer_name = "apksigner.bat" if os.name == "nt" else "apksigner"
    versions = sorted(
        [p for p in bt_dir.iterdir() if p.is_dir()],
        key=lambda p: _parse_version_tuple(p.name),
        reverse=True,
    )
    for v in versions:
        cand = v / signer_name
        if cand.is_file():
            return cand.resolve()
    return None


def _sdk_is_valid(sdk_dir: Path) -> bool:
    if not sdk_dir or not sdk_dir.is_dir():
        return False
    has_apksigner = find_apksigner(sdk_dir) is not None
    platforms = sdk_dir / "platforms"
    has_platform = platforms.is_dir() and any(
        p.is_dir() and p.name.startswith("android-") for p in platforms.iterdir()
    )
    return has_apksigner and has_platform


def find_android_sdk(override: Optional[str] = None) -> Optional[Path]:
    candidates: List[Path] = []
    if override:
        candidates.append(Path(override))
    for env_key in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        val = os.environ.get(env_key)
        if val:
            candidates.append(Path(val))
    if os.name == "nt":
        local = os.environ.get("LOCALAPPDATA")
        if local:
            candidates.append(Path(local) / "Android" / "Sdk")
        candidates.append(Path(r"C:\Android\Sdk"))
    else:
        candidates.append(Path.home() / "Android" / "Sdk")
        candidates.append(Path.home() / "Library" / "Android" / "sdk")

    for c in candidates:
        if _sdk_is_valid(c):
            return c.resolve()
    return None


def find_debug_keystore(godot_exe: Optional[Path]) -> Optional[Path]:
    candidates: List[Path] = []
    if godot_exe is not None:
        candidates.append(godot_exe.parent / "editor_data" / "keystores" / "debug.keystore")
    candidates.append(Path.home() / ".android" / "debug.keystore")
    for c in candidates:
        if c.is_file():
            return c
    return None


def detect_environment(
    godot_override: Optional[str] = None,
    jdk_override: Optional[str] = None,
    ffmpeg_override: Optional[str] = None,
    sdk_override: Optional[str] = None,
) -> Dict[str, Any]:
    godot_exe = find_godot(godot_override)
    templates = find_export_templates(godot_exe)
    jdk_dir = find_jdk(jdk_override)
    ffmpeg_exe = find_ffmpeg(ffmpeg_override)
    sdk_dir = find_android_sdk(sdk_override)
    apksigner = find_apksigner(sdk_dir)
    debug_ks = find_debug_keystore(godot_exe)
    return {
        "godot": godot_exe,
        "templates": templates,
        "jdk": jdk_dir,
        "ffmpeg": ffmpeg_exe,
        "android_sdk": sdk_dir,
        "apksigner": apksigner,
        "debug_keystore": debug_ks,
    }


# ---------------------------------------------------------------------------
# Build pipeline
# ---------------------------------------------------------------------------

def _creation_flags() -> int:
    if os.name == "nt":
        return getattr(subprocess, "CREATE_NO_WINDOW", 0)
    return 0


def _stream_subprocess(
    cmd: List[str],
    log_cb: Callable[[str], None],
    cwd: Optional[Path] = None,
    env: Optional[Dict[str, str]] = None,
    cancel_event: Optional[threading.Event] = None,
) -> int:
    proc = subprocess.Popen(
        cmd,
        cwd=str(cwd) if cwd else None,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        creationflags=_creation_flags(),
    )
    assert proc.stdout is not None
    try:
        for line in proc.stdout:
            if cancel_event and cancel_event.is_set():
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                raise RuntimeError("Build cancelled by user.")
            stripped = line.rstrip("\r\n")
            if stripped:
                log_cb(stripped)
    finally:
        proc.stdout.close()
    return proc.wait()


def _ensure_font(project_root: Path, log_cb: Callable[[str], None]) -> None:
    font_path = project_root / "assets" / "fonts" / "playman_bold.ttf"
    if font_path.is_file():
        return
    if os.name == "nt":
        win_font = Path(r"C:\Windows\Fonts\tahomabd.ttf")
        if win_font.is_file():
            font_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(win_font, font_path)
            log_cb(f"[font] Copied fallback font from {win_font}")
            return
    log_cb("[font] WARNING: assets/fonts/playman_bold.ttf not found.")


def _clean_generated_assets(
    project_root: Path,
    reuse_audio: Optional[Path],
    log_cb: Callable[[str], None],
) -> None:
    raw_dir = project_root / "assets" / "raw_extracted"
    if raw_dir.exists():
        shutil.rmtree(raw_dir)
        log_cb("[clean] Removed old assets/raw_extracted/")

    audio_dir = project_root / "assets" / "audio"
    if audio_dir.exists() and not reuse_audio:
        shutil.rmtree(audio_dir)
        log_cb("[clean] Removed old assets/audio/")

    for rel in ("assets/icon.png", "assets/icon.png.import", "assets/icon.ico"):
        p = project_root / rel
        if p.is_file():
            p.unlink()
            log_cb(f"[clean] Removed old {rel}")


def _existing_preset_has_valid_keystore(presets_path: Path) -> bool:
    if not presets_path.is_file():
        return False
    text = presets_path.read_text(encoding="utf-8", errors="replace")
    m = re.search(r'^keystore/release="([^"]*)"', text, re.MULTILINE)
    if not m:
        return False
    ks_val = m.group(1).strip()
    if not ks_val or ks_val == "__KEYSTORE_PATH__":
        return False
    return Path(ks_val).is_file()


def _prepare_export_presets(
    project_root: Path,
    need_android: bool,
    jdk_dir: Optional[Path],
    keystore: Optional[Path],
    ks_alias: Optional[str],
    ks_pass: Optional[str],
    log_cb: Callable[[str], None],
) -> None:
    template_path = project_root / "export_presets.template.cfg"
    presets_path = project_root / "export_presets.cfg"
    if not template_path.is_file():
        raise FileNotFoundError(f"Missing {template_path}")

    if need_android:
        if keystore is not None:
            if not keystore.is_file():
                raise FileNotFoundError(f"Specified keystore not found: {keystore}")
            ks_path_str = keystore.resolve().as_posix()
            alias_str = ks_alias or LOCAL_KS_ALIAS
            pass_str = ks_pass or ""
            rendered = (
                template_path.read_text(encoding="utf-8")
                .replace("__KEYSTORE_PATH__", ks_path_str)
                .replace("__KEYSTORE_USER__", alias_str)
                .replace("__KEYSTORE_PASS__", pass_str)
            )
            presets_path.write_text(rendered, encoding="utf-8")
            log_cb(f"[presets] Configured export_presets.cfg with custom keystore: {ks_path_str}")
            return

        if _existing_preset_has_valid_keystore(presets_path):
            log_cb("[presets] Preserving existing export_presets.cfg with valid local keystore.")
            return

        if jdk_dir is None:
            raise RuntimeError("JDK with keytool is required to generate an Android release keystore.")

        ks_dir = project_root / LOCAL_KS_DIR
        ks_dir.mkdir(parents=True, exist_ok=True)
        local_ks = ks_dir / LOCAL_KS_FILE
        if not local_ks.is_file():
            keytool_exe = jdk_dir / "bin" / f"keytool{_exe_suffix()}"
            log_cb(f"[keystore] Generating local release keystore at {local_ks}...")
            rc = _stream_subprocess(
                [
                    str(keytool_exe),
                    "-genkeypair",
                    "-v",
                    "-keystore",
                    str(local_ks),
                    "-alias",
                    LOCAL_KS_ALIAS,
                    "-keyalg",
                    "RSA",
                    "-keysize",
                    "2048",
                    "-validity",
                    "10000",
                    "-storepass",
                    LOCAL_KS_PASS,
                    "-keypass",
                    LOCAL_KS_PASS,
                    "-dname",
                    DEFAULT_KEYTOOL_DNAME,
                ],
                log_cb,
            )
            if rc != 0 or not local_ks.is_file():
                raise RuntimeError(f"keytool failed with exit code {rc}")
        else:
            log_cb(f"[keystore] Reusing existing local keystore: {local_ks}")

        rendered = (
            template_path.read_text(encoding="utf-8")
            .replace("__KEYSTORE_PATH__", local_ks.resolve().as_posix())
            .replace("__KEYSTORE_USER__", LOCAL_KS_ALIAS)
            .replace("__KEYSTORE_PASS__", LOCAL_KS_PASS)
        )
        presets_path.write_text(rendered, encoding="utf-8")
        log_cb("[presets] Generated export_presets.cfg from template.")
    else:
        if not presets_path.is_file():
            rendered = (
                template_path.read_text(encoding="utf-8")
                .replace("__KEYSTORE_PATH__", "")
                .replace("__KEYSTORE_USER__", "")
                .replace("__KEYSTORE_PASS__", "")
            )
            presets_path.write_text(rendered, encoding="utf-8")
            log_cb("[presets] Generated export_presets.cfg from template (Windows-only).")
        else:
            log_cb("[presets] Using existing export_presets.cfg.")


def run_build(
    jar_path: Path,
    targets: List[str],
    out_dir: Path,
    godot_exe: Optional[Path] = None,
    jdk_dir: Optional[Path] = None,
    ffmpeg_exe: Optional[Path] = None,
    android_sdk: Optional[Path] = None,
    keystore: Optional[Path] = None,
    ks_alias: Optional[str] = None,
    ks_pass: Optional[str] = None,
    reuse_audio: Optional[Path] = None,
    project_root: Path = PROJECT_ROOT,
    log_cb: Callable[[str], None] = print,
    progress_cb: Optional[Callable[[int, str], None]] = None,
    cancel_event: Optional[threading.Event] = None,
) -> Dict[str, Any]:
    def report(pct: int, msg: str) -> None:
        if progress_cb:
            progress_cb(pct, msg)

    norm_targets: List[str] = []
    for t in targets:
        tl = t.strip().lower()
        if tl in ("windows", "android") and tl not in norm_targets:
            norm_targets.append(tl)
    if not norm_targets:
        raise ValueError("No valid build targets specified (choose windows and/or android).")

    need_win = "windows" in norm_targets
    need_android = "android" in norm_targets

    # Resolve tools
    env_info = detect_environment(
        godot_override=str(godot_exe) if godot_exe else None,
        jdk_override=str(jdk_dir) if jdk_dir else None,
        ffmpeg_override=str(ffmpeg_exe) if ffmpeg_exe else None,
        sdk_override=str(android_sdk) if android_sdk else None,
    )
    godot_bin: Optional[Path] = env_info["godot"]
    jdk_bin: Optional[Path] = env_info["jdk"]
    ffmpeg_bin: Optional[Path] = env_info["ffmpeg"]
    sdk_bin: Optional[Path] = env_info["android_sdk"]
    templates = env_info["templates"]

    if godot_bin is None:
        raise FileNotFoundError("Godot 4.8 executable not found. Please install Godot 4.8 or specify its path.")
    if need_win and not templates["windows"]:
        raise FileNotFoundError(
            f"Godot {GODOT_VERSION_TAG} Windows export template (windows_release_x86_64.exe) not found."
        )
    if need_android and not templates["android"]:
        raise FileNotFoundError(
            f"Godot {GODOT_VERSION_TAG} Android export template (android_release.apk) not found."
        )
    if not reuse_audio:
        if jdk_bin is None:
            raise FileNotFoundError("JDK (javac/java/keytool) not found. Install JDK 21 or specify its path.")
        if ffmpeg_bin is None:
            raise FileNotFoundError("FFmpeg not found. Install ffmpeg / imageio-ffmpeg or specify its path.")
    if need_android:
        if jdk_bin is None:
            raise FileNotFoundError("JDK 21 is required for Android APK signing/export.")
        if sdk_bin is None:
            raise FileNotFoundError(
                "Android SDK (with build-tools/apksigner and platforms/android-*) not found."
            )
        if env_info["debug_keystore"] is None:
            log_cb(
                "[hint] Godot debug.keystore not found in editor_data/keystores/ or ~/.android/. "
                "If Godot complains during Android export, configure it in Godot Editor Settings."
            )

    # Step 1 (5%): Validate JAR
    report(5, "Validating JAR...")
    log_cb(f"[1/7] Validating JAR: {jar_path}")
    val = validate_jar(jar_path)
    if not val["ok"]:
        raise ValueError(f"{val['error_ru']} / {val['error_en']}")
    info = val["info"]
    log_cb(
        f"[validate] OK — {info.get('resolution')} | {info.get('slot_count')} sprites | "
        f"{info.get('palette_count')} palettes | {info.get('midi_tracks')} MIDI tracks | "
        f"MIDlet: {info.get('midlet_name', 'unknown')}"
    )

    # Step 2 (10%): Clean generated assets & ensure font
    report(10, "Cleaning previous assets...")
    log_cb("[2/7] Cleaning generated assets...")
    _clean_generated_assets(project_root, reuse_audio, log_cb)
    _ensure_font(project_root, log_cb)

    # Step 3 (40%): Extract from JAR
    report(20, "Extracting sprites, levels & audio from JAR...")
    log_cb("[3/7] Running extract_from_jar.py...")
    extract_cmd = [sys.executable, str(project_root / "tools" / "extract_from_jar.py"), "--jar", str(jar_path)]
    if jdk_bin:
        extract_cmd.extend(["--jdk", str(jdk_bin)])
    if ffmpeg_bin:
        extract_cmd.extend(["--ffmpeg", str(ffmpeg_bin)])
    if reuse_audio:
        extract_cmd.extend(["--reuse-audio", str(reuse_audio)])
    rc = _stream_subprocess(extract_cmd, log_cb, cwd=project_root, cancel_event=cancel_event)
    if rc != 0:
        raise RuntimeError(f"extract_from_jar.py failed with exit code {rc}")
    report(40, "Extraction complete.")

    # Step 4 (50%): Generate icons
    report(45, "Generating icons...")
    log_cb("[4/7] Running make_icon.py...")
    rc = _stream_subprocess(
        [sys.executable, str(project_root / "tools" / "make_icon.py")],
        log_cb,
        cwd=project_root,
        cancel_event=cancel_event,
    )
    if rc != 0:
        raise RuntimeError(f"make_icon.py failed with exit code {rc}")
    report(50, "Icons generated.")

    # Step 5 (65%): Prepare presets & Godot --import
    report(55, "Preparing export presets & importing assets in Godot...")
    log_cb("[5/7] Preparing export_presets.cfg and running Godot --import...")
    _prepare_export_presets(
        project_root=project_root,
        need_android=need_android,
        jdk_dir=jdk_bin,
        keystore=keystore,
        ks_alias=ks_alias,
        ks_pass=ks_pass,
        log_cb=log_cb,
    )
    base_env = os.environ.copy()
    if jdk_bin:
        base_env["JAVA_HOME"] = str(jdk_bin)
        base_env["PATH"] = str(jdk_bin / "bin") + os.pathsep + base_env.get("PATH", "")
    if sdk_bin:
        base_env["ANDROID_HOME"] = str(sdk_bin)
        base_env["ANDROID_SDK_ROOT"] = str(sdk_bin)

    rc = _stream_subprocess(
        [str(godot_bin), "--headless", "--path", str(project_root), "--import"],
        log_cb,
        cwd=project_root,
        env=base_env,
        cancel_event=cancel_event,
    )
    if rc != 0:
        raise RuntimeError(f"Godot --import failed with exit code {rc}")
    report(65, "Godot asset import complete.")

    out_dir.mkdir(parents=True, exist_ok=True)
    outputs: List[Dict[str, Any]] = []

    # Step 6 (80%): Export Windows
    if need_win:
        report(70, "Exporting Windows (.exe)...")
        win_out = out_dir / EXE_NAME
        if win_out.exists():
            win_out.unlink()
        log_cb(f"[6/7] Exporting Windows Desktop -> {win_out}")
        rc = _stream_subprocess(
            [
                str(godot_bin),
                "--headless",
                "--path",
                str(project_root),
                "--export-release",
                "Windows Desktop",
                str(win_out),
            ],
            log_cb,
            cwd=project_root,
            env=base_env,
            cancel_event=cancel_event,
        )
        if rc != 0:
            raise RuntimeError(f"Windows export failed with exit code {rc}")
        if not win_out.is_file() or win_out.stat().st_size < MIN_OUTPUT_BYTES:
            raise RuntimeError(f"Windows output missing or unexpectedly small: {win_out}")
        size_b = win_out.stat().st_size
        digest = sha256_file(win_out)
        log_cb(f"[windows] OK: {win_out} ({size_b:,} bytes) SHA256={digest}")
        outputs.append({"target": "windows", "path": str(win_out), "size": size_b, "sha256": digest})
        report(80, "Windows export complete.")
    else:
        log_cb("[6/7] Skipping Windows export (not selected).")

    # Step 7 (95%): Export Android
    if need_android:
        report(85, "Exporting Android (.apk)...")
        apk_out = out_dir / APK_NAME
        if apk_out.exists():
            apk_out.unlink()
        log_cb(f"[7/7] Exporting Android -> {apk_out}")
        rc = _stream_subprocess(
            [
                str(godot_bin),
                "--headless",
                "--path",
                str(project_root),
                "--export-release",
                "Android",
                str(apk_out),
            ],
            log_cb,
            cwd=project_root,
            env=base_env,
            cancel_event=cancel_event,
        )
        if rc != 0:
            raise RuntimeError(f"Android export failed with exit code {rc}")
        if not apk_out.is_file() or apk_out.stat().st_size < MIN_OUTPUT_BYTES:
            raise RuntimeError(f"Android output missing or unexpectedly small: {apk_out}")

        signed_ok = False
        apksigner = env_info["apksigner"]
        if apksigner is not None:
            log_cb(f"[android] Verifying APK signature via {apksigner}...")
            verify_rc = _stream_subprocess(
                [str(apksigner), "verify", "--print-certs", str(apk_out)],
                log_cb,
                env=base_env,
                cancel_event=cancel_event,
            )
            if verify_rc != 0:
                raise RuntimeError(f"apksigner verification failed with exit code {verify_rc}")
            signed_ok = True

        size_b = apk_out.stat().st_size
        digest = sha256_file(apk_out)
        log_cb(f"[android] OK: {apk_out} ({size_b:,} bytes) SHA256={digest}")
        outputs.append(
            {"target": "android", "path": str(apk_out), "size": size_b, "sha256": digest, "verified": signed_ok}
        )
        report(95, "Android export complete.")
    else:
        log_cb("[7/7] Skipping Android export (not selected).")

    report(100, "Done!")
    log_cb("=== BUILD COMPLETE ===")
    for item in outputs:
        log_cb(f"  [{item['target'].upper()}] {item['path']} ({item['size'] / (1024 * 1024):.2f} MB)")
    return {"ok": True, "outputs": outputs, "jar_info": info}


# ---------------------------------------------------------------------------
# GUI (Tkinter — Playman dark palette, RU / EN toggle)
# ---------------------------------------------------------------------------

STRINGS: Dict[str, Dict[str, str]] = {
    "ru": {
        "title": "Playman Extreme Running Remake — Сборщик",
        "header_title": "PLAYMAN EXTREME RUNNING REMAKE",
        "header_sub": "Сборщик BYOJ • Windows (.exe) и Android (.apk) из оригинального JAR 240×320",
        "lang_btn": "EN",
        "sec_jar": "1. Оригинальный JAR (240×320, не Nokia, любая локализация)",
        "browse": "Обзор...",
        "jar_empty": "Выберите файл .jar (версия 240×320 не для Nokia; язык оригинала не важен).",
        "jar_ok": "✓ Подходит: {res} • {slots} спрайтов • 12 районов • {midi} MIDI • {name}",
        "jar_bad": "✗ {err}",
        "sec_targets": "2. Что собирать и куда сохранять",
        "chk_win": "Windows (.exe, x86_64)",
        "chk_and": "Android (.apk, arm64 / armv7 / x86_64)",
        "out_label": "Папка вывода:",
        "sec_env": "3. Окружение (автопоиск + выбор вручную)",
        "env_godot": "Godot 4.8:",
        "env_jdk": "JDK (21+):",
        "env_ffmpeg": "FFmpeg:",
        "env_sdk": "Android SDK:",
        "env_opt": "необяз.",
        "env_missing": "не найдено",
        "env_no_tpl": "нет шаблонов",
        "sec_build": "4. Сборка и лог",
        "btn_build": "Собрать выбранное",
        "btn_building": "Идёт сборка...",
        "btn_open": "Открыть папку",
        "stage_idle": "Готово к сборке.",
        "stage_done": "Сборка успешно завершена!",
        "stage_err": "Ошибка сборки.",
        "dlg_jar": "Выберите Playman Extreme Running 240×320 (.jar)",
        "dlg_dir": "Выберите папку",
        "dlg_exe": "Выберите исполняемый файл",
        "msg_done_title": "Готово",
        "msg_done_body": "Сборка завершена!\n\n{files}",
        "msg_err_title": "Ошибка",
    },
    "en": {
        "title": "Playman Extreme Running Remake — Builder",
        "header_title": "PLAYMAN EXTREME RUNNING REMAKE",
        "header_sub": "BYOJ Builder • Compile Windows (.exe) & Android (.apk) from original 240×320 JAR",
        "lang_btn": "RU",
        "sec_jar": "1. Original JAR (240×320, non-Nokia, any localization)",
        "browse": "Browse...",
        "jar_empty": "Select a .jar file (non-Nokia 240×320 edition; any language is accepted).",
        "jar_ok": "✓ Valid: {res} • {slots} sprites • 12 districts • {midi} MIDI • {name}",
        "jar_bad": "✗ {err}",
        "sec_targets": "2. Targets & output folder",
        "chk_win": "Windows (.exe, x86_64)",
        "chk_and": "Android (.apk, arm64 / armv7 / x86_64)",
        "out_label": "Output folder:",
        "sec_env": "3. Toolchain (auto-detected + manual override)",
        "env_godot": "Godot 4.8:",
        "env_jdk": "JDK (21+):",
        "env_ffmpeg": "FFmpeg:",
        "env_sdk": "Android SDK:",
        "env_opt": "optional",
        "env_missing": "not found",
        "env_no_tpl": "no templates",
        "sec_build": "4. Build & log",
        "btn_build": "Build Selected",
        "btn_building": "Building...",
        "btn_open": "Open Folder",
        "stage_idle": "Ready to build.",
        "stage_done": "Build finished successfully!",
        "stage_err": "Build failed.",
        "dlg_jar": "Select Playman Extreme Running 240×320 (.jar)",
        "dlg_dir": "Select Folder",
        "dlg_exe": "Select Executable",
        "msg_done_title": "Complete",
        "msg_done_body": "Build complete!\n\n{files}",
        "msg_err_title": "Error",
    },
}


class PlaymanBuilderApp:
    BG = "#1B1B1E"
    CARD = "#26262B"
    INPUT_BG = "#141417"
    ORANGE = "#FF400E"
    ORANGE_HOVER = "#FF5A2E"
    FG = "#F2F2F5"
    MUTED = "#A0A3AD"
    OK = "#3CC86E"
    ERR = "#FF5C5C"
    BORDER = "#3A3B42"

    def __init__(self, root: Any, initial_lang: str = "ru") -> None:
        import tkinter as tk
        from tkinter import ttk

        self.tk = tk
        self.ttk = ttk
        self.root = root
        self.lang = initial_lang if initial_lang in STRINGS else "ru"
        self.jar_valid = False
        self.last_validation: Optional[Dict[str, Any]] = None
        self.building = False
        self.cancel_event = threading.Event()

        self.jar_var = tk.StringVar()
        self.out_var = tk.StringVar(value=str(PROJECT_ROOT / "builds"))
        self.win_var = tk.BooleanVar(value=True)
        self.and_var = tk.BooleanVar(value=True)
        self.godot_var = tk.StringVar()
        self.jdk_var = tk.StringVar()
        self.ffmpeg_var = tk.StringVar()
        self.sdk_var = tk.StringVar()
        self.stage_var = tk.StringVar()

        self._configure_window()
        self._configure_styles()
        self._build_ui()
        self._autodetect_env()
        self._autodetect_jar()
        self._apply_lang()

    def _tr(self, key: str, **kwargs: Any) -> str:
        text = STRINGS[self.lang][key]
        return text.format(**kwargs) if kwargs else text

    def _configure_window(self) -> None:
        self.root.configure(bg=self.BG)
        self.root.geometry("820x720")
        self.root.minsize(720, 620)
        self.root.title(self._tr("title"))

    def _configure_styles(self) -> None:
        style = self.ttk.Style(self.root)
        try:
            style.theme_use("clam")
        except Exception:
            pass
        style.configure(
            "Orange.Horizontal.TProgressbar",
            troughcolor=self.INPUT_BG,
            background=self.ORANGE,
            bordercolor=self.BORDER,
            lightcolor=self.ORANGE,
            darkcolor=self.ORANGE,
        )

    def _make_card(self, parent: Any) -> Tuple[Any, Any]:
        tk = self.tk
        card = tk.Frame(parent, bg=self.CARD, highlightbackground=self.BORDER, highlightthickness=1)
        card.pack(fill="x", padx=14, pady=(0, 10))
        hdr = tk.Label(card, bg=self.CARD, fg=self.ORANGE, font=("Segoe UI", 9, "bold"), anchor="w")
        hdr.pack(fill="x", padx=12, pady=(8, 4))
        body = tk.Frame(card, bg=self.CARD)
        body.pack(fill="x", padx=12, pady=(0, 10))
        return hdr, body

    def _make_btn(self, parent: Any, text: str, cmd: Callable[[], None], primary: bool = False, width: int = 0) -> Any:
        tk = self.tk
        bg = self.ORANGE if primary else "#34363E"
        fg = "#FFFFFF" if primary else self.FG
        abg = self.ORANGE_HOVER if primary else "#444752"
        kw: Dict[str, Any] = {
            "text": text,
            "command": cmd,
            "bg": bg,
            "fg": fg,
            "activebackground": abg,
            "activeforeground": "#FFFFFF",
            "relief": "flat",
            "bd": 0,
            "cursor": "hand2",
            "font": ("Segoe UI", 10 if primary else 9, "bold" if primary else "normal"),
            "padx": 12 if primary else 9,
            "pady": 7 if primary else 4,
        }
        if width:
            kw["width"] = width
        return tk.Button(parent, **kw)

    def _make_entry(self, parent: Any, var: Any) -> Any:
        return self.tk.Entry(
            parent,
            textvariable=var,
            bg=self.INPUT_BG,
            fg=self.FG,
            insertbackground=self.FG,
            relief="flat",
            highlightbackground=self.BORDER,
            highlightcolor=self.ORANGE,
            highlightthickness=1,
            font=("Consolas", 9),
        )

    def _build_ui(self) -> None:
        tk = self.tk

        # Header banner
        header = tk.Frame(self.root, bg="#141417", height=64)
        header.pack(fill="x", pady=(0, 12))
        accent = tk.Frame(header, bg=self.ORANGE, width=6)
        accent.pack(side="left", fill="y")
        title_box = tk.Frame(header, bg="#141417")
        title_box.pack(side="left", fill="both", expand=True, padx=14, pady=10)
        self.lbl_header_title = tk.Label(
            title_box, bg="#141417", fg=self.FG, font=("Segoe UI", 14, "bold"), anchor="w"
        )
        self.lbl_header_title.pack(fill="x")
        self.lbl_header_sub = tk.Label(
            title_box, bg="#141417", fg=self.MUTED, font=("Segoe UI", 9), anchor="w"
        )
        self.lbl_header_sub.pack(fill="x")
        self.btn_lang = self._make_btn(header, "EN", self._toggle_lang, primary=False, width=4)
        self.btn_lang.pack(side="right", padx=14, pady=16)

        # Card 1: JAR selection
        self.hdr_jar, jar_body = self._make_card(self.root)
        jar_row = tk.Frame(jar_body, bg=self.CARD)
        jar_row.pack(fill="x")
        self.ent_jar = self._make_entry(jar_row, self.jar_var)
        self.ent_jar.pack(side="left", fill="x", expand=True, ipady=4)
        self.ent_jar.bind("<FocusOut>", lambda _e: self._validate_current_jar())
        self.ent_jar.bind("<Return>", lambda _e: self._validate_current_jar())
        self.btn_jar_browse = self._make_btn(jar_row, "", self._browse_jar)
        self.btn_jar_browse.pack(side="left", padx=(8, 0))
        self.lbl_jar_status = tk.Label(
            jar_body, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 9), anchor="w", justify="left", wraplength=740
        )
        self.lbl_jar_status.pack(fill="x", pady=(6, 0))

        # Card 2: Targets & output dir
        self.hdr_targets, tgt_body = self._make_card(self.root)
        chk_row = tk.Frame(tgt_body, bg=self.CARD)
        chk_row.pack(fill="x", pady=(0, 8))
        self.chk_win = tk.Checkbutton(
            chk_row,
            variable=self.win_var,
            command=self._refresh_controls,
            bg=self.CARD,
            fg=self.FG,
            selectcolor=self.INPUT_BG,
            activebackground=self.CARD,
            activeforeground=self.FG,
            font=("Segoe UI", 10, "bold"),
        )
        self.chk_win.pack(side="left", padx=(0, 22))
        self.chk_and = tk.Checkbutton(
            chk_row,
            variable=self.and_var,
            command=self._refresh_controls,
            bg=self.CARD,
            fg=self.FG,
            selectcolor=self.INPUT_BG,
            activebackground=self.CARD,
            activeforeground=self.FG,
            font=("Segoe UI", 10, "bold"),
        )
        self.chk_and.pack(side="left")

        out_row = tk.Frame(tgt_body, bg=self.CARD)
        out_row.pack(fill="x")
        self.lbl_out = tk.Label(out_row, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 9), width=14, anchor="w")
        self.lbl_out.pack(side="left")
        self.ent_out = self._make_entry(out_row, self.out_var)
        self.ent_out.pack(side="left", fill="x", expand=True, ipady=4)
        self.btn_out_browse = self._make_btn(out_row, "", self._browse_out)
        self.btn_out_browse.pack(side="left", padx=(8, 0))

        # Card 3: Environment
        self.hdr_env, env_body = self._make_card(self.root)
        self.env_rows: Dict[str, Dict[str, Any]] = {}
        for key, var, is_dir in (
            ("godot", self.godot_var, False),
            ("jdk", self.jdk_var, True),
            ("ffmpeg", self.ffmpeg_var, False),
            ("sdk", self.sdk_var, True),
        ):
            row = tk.Frame(env_body, bg=self.CARD)
            row.pack(fill="x", pady=2)
            dot = tk.Label(row, text="●", bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 10), width=2)
            dot.pack(side="left")
            lbl = tk.Label(row, bg=self.CARD, fg=self.FG, font=("Segoe UI", 9), width=13, anchor="w")
            lbl.pack(side="left")
            ent = self._make_entry(row, var)
            ent.pack(side="left", fill="x", expand=True, ipady=2)
            ent.bind("<FocusOut>", lambda _e: self._refresh_env_status())
            status = tk.Label(row, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 8), width=13, anchor="w")
            status.pack(side="left", padx=(6, 0))
            btn = self._make_btn(row, "...", lambda v=var, d=is_dir: self._browse_tool(v, d), width=3)
            btn.pack(side="left", padx=(4, 0))
            self.env_rows[key] = {"dot": dot, "lbl": lbl, "ent": ent, "status": status, "btn": btn, "var": var}

        # Card 4: Build & log
        self.hdr_build, build_body = self._make_card(self.root)
        btn_row = tk.Frame(build_body, bg=self.CARD)
        btn_row.pack(fill="x", pady=(0, 8))
        self.btn_build = self._make_btn(btn_row, "", self._start_build, primary=True)
        self.btn_build.pack(side="left")
        self.btn_open = self._make_btn(btn_row, "", self._open_output_dir)
        self.btn_open.pack(side="left", padx=(10, 0))
        self.lbl_stage = tk.Label(btn_row, textvariable=self.stage_var, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 9))
        self.lbl_stage.pack(side="right")

        self.progress = self.ttk.Progressbar(
            build_body, mode="determinate", maximum=100, style="Orange.Horizontal.TProgressbar"
        )
        self.progress.pack(fill="x", pady=(0, 8))

        log_frame = tk.Frame(build_body, bg=self.INPUT_BG)
        log_frame.pack(fill="both", expand=True)
        self.log_text = tk.Text(
            log_frame,
            height=11,
            bg=self.INPUT_BG,
            fg="#DCDDE4",
            font=("Consolas", 8),
            relief="flat",
            wrap="word",
            state="disabled",
        )
        sb = tk.Scrollbar(log_frame, command=self.log_text.yview)
        self.log_text.configure(yscrollcommand=sb.set)
        sb.pack(side="right", fill="y")
        self.log_text.pack(side="left", fill="both", expand=True, padx=4, pady=4)

        # Allow card 4 to grow with window
        build_body.master.pack_configure(fill="both", expand=True)

    def _apply_lang(self) -> None:
        self.root.title(self._tr("title"))
        self.lbl_header_title.config(text=self._tr("header_title"))
        self.lbl_header_sub.config(text=self._tr("header_sub"))
        self.btn_lang.config(text=self._tr("lang_btn"))
        self.hdr_jar.config(text=self._tr("sec_jar"))
        self.btn_jar_browse.config(text=self._tr("browse"))
        self.hdr_targets.config(text=self._tr("sec_targets"))
        self.chk_win.config(text=self._tr("chk_win"))
        self.chk_and.config(text=self._tr("chk_and"))
        self.lbl_out.config(text=self._tr("out_label"))
        self.btn_out_browse.config(text=self._tr("browse"))
        self.hdr_env.config(text=self._tr("sec_env"))
        self.env_rows["godot"]["lbl"].config(text=self._tr("env_godot"))
        self.env_rows["jdk"]["lbl"].config(text=self._tr("env_jdk"))
        self.env_rows["ffmpeg"]["lbl"].config(text=self._tr("env_ffmpeg"))
        self.env_rows["sdk"]["lbl"].config(text=self._tr("env_sdk"))
        self.hdr_build.config(text=self._tr("sec_build"))
        self.btn_build.config(text=self._tr("btn_building") if self.building else self._tr("btn_build"))
        self.btn_open.config(text=self._tr("btn_open"))
        if not self.building and self.progress["value"] == 0:
            self.stage_var.set(self._tr("stage_idle"))
        self._render_jar_status()
        self._refresh_env_status()
        self._refresh_controls()

    def _toggle_lang(self) -> None:
        self.lang = "en" if self.lang == "ru" else "ru"
        self._apply_lang()

    def _autodetect_env(self) -> None:
        env = detect_environment()
        if env["godot"]:
            self.godot_var.set(str(env["godot"]))
        if env["jdk"]:
            self.jdk_var.set(str(env["jdk"]))
        if env["ffmpeg"]:
            self.ffmpeg_var.set(str(env["ffmpeg"]))
        if env["android_sdk"]:
            self.sdk_var.set(str(env["android_sdk"]))

    def _autodetect_jar(self) -> None:
        for base in (PROJECT_ROOT, PROJECT_ROOT.parent):
            if not base.is_dir():
                continue
            for cand in sorted(base.glob("*.jar")):
                res = validate_jar(cand)
                if res["ok"]:
                    self._set_jar_path(str(cand))
                    return

    def _set_jar_path(self, path_str: str) -> None:
        self.jar_var.set(path_str)
        self._validate_current_jar()

    def _validate_current_jar(self) -> None:
        p = self.jar_var.get().strip()
        if not p:
            self.jar_valid = False
            self.last_validation = None
        else:
            res = validate_jar(Path(p))
            self.last_validation = res
            self.jar_valid = bool(res["ok"])
        self._render_jar_status()
        self._refresh_controls()

    def _render_jar_status(self) -> None:
        if not self.last_validation:
            self.lbl_jar_status.config(text=self._tr("jar_empty"), fg=self.MUTED)
            return
        if self.last_validation["ok"]:
            info = self.last_validation["info"]
            self.lbl_jar_status.config(
                text=self._tr(
                    "jar_ok",
                    res=info.get("resolution", "240x320"),
                    slots=info.get("slot_count", 1080),
                    midi=info.get("midi_tracks", 17),
                    name=info.get("midlet_name", "Playman"),
                ),
                fg=self.OK,
            )
        else:
            err = self.last_validation["error_ru"] if self.lang == "ru" else self.last_validation["error_en"]
            self.lbl_jar_status.config(text=self._tr("jar_bad", err=err), fg=self.ERR)

    def _refresh_env_status(self) -> Dict[str, Any]:
        env = detect_environment(
            godot_override=self.godot_var.get().strip() or None,
            jdk_override=self.jdk_var.get().strip() or None,
            ffmpeg_override=self.ffmpeg_var.get().strip() or None,
            sdk_override=self.sdk_var.get().strip() or None,
        )
        need_win = bool(self.win_var.get())
        need_and = bool(self.and_var.get())

        tpl = env["templates"]
        godot_ok = env["godot"] is not None and (not need_win or tpl["windows"]) and (not need_and or tpl["android"])
        godot_msg = "OK" if godot_ok else (self._tr("env_missing") if env["godot"] is None else self._tr("env_no_tpl"))
        self._set_env_row("godot", godot_ok, godot_msg)

        jdk_ok = env["jdk"] is not None
        self._set_env_row("jdk", jdk_ok, "OK" if jdk_ok else self._tr("env_missing"))

        ff_ok = env["ffmpeg"] is not None
        self._set_env_row("ffmpeg", ff_ok, "OK" if ff_ok else self._tr("env_missing"))

        sdk_ok = env["android_sdk"] is not None
        if not need_and:
            self.env_rows["sdk"]["dot"].config(fg=self.MUTED)
            self.env_rows["sdk"]["status"].config(text=self._tr("env_opt"), fg=self.MUTED)
        else:
            self._set_env_row("sdk", sdk_ok, "OK" if sdk_ok else self._tr("env_missing"))
        return env

    def _set_env_row(self, key: str, ok: bool, msg: str) -> None:
        self.env_rows[key]["dot"].config(fg=self.OK if ok else self.ERR)
        self.env_rows[key]["status"].config(text=msg, fg=self.OK if ok else self.ERR)

    def _refresh_controls(self) -> None:
        env = self._refresh_env_status()
        has_target = bool(self.win_var.get()) or bool(self.and_var.get())
        need_and = bool(self.and_var.get())
        need_win = bool(self.win_var.get())
        tpl = env["templates"]
        env_ok = (
            env["godot"] is not None
            and (not need_win or tpl["windows"])
            and (not need_and or tpl["android"])
            and env["jdk"] is not None
            and env["ffmpeg"] is not None
            and (not need_and or env["android_sdk"] is not None)
        )
        can_build = (not self.building) and self.jar_valid and has_target and env_ok
        self.btn_build.config(state="normal" if can_build else "disabled")

    def _browse_jar(self) -> None:
        from tkinter import filedialog

        path = filedialog.askopenfilename(
            title=self._tr("dlg_jar"),
            filetypes=[("Java Archive (*.jar)", "*.jar"), ("All files (*.*)", "*.*")],
        )
        if path:
            self._set_jar_path(path)

    def _browse_out(self) -> None:
        from tkinter import filedialog

        path = filedialog.askdirectory(title=self._tr("dlg_dir"), initialdir=self.out_var.get() or str(PROJECT_ROOT))
        if path:
            self.out_var.set(path)

    def _browse_tool(self, var: Any, is_dir: bool) -> None:
        from tkinter import filedialog

        if is_dir:
            path = filedialog.askdirectory(title=self._tr("dlg_dir"))
        else:
            path = filedialog.askopenfilename(title=self._tr("dlg_exe"))
        if path:
            var.set(path)
            self._refresh_controls()

    def _open_output_dir(self) -> None:
        target = Path(self.out_var.get().strip() or (PROJECT_ROOT / "builds"))
        target.mkdir(parents=True, exist_ok=True)
        if os.name == "nt":
            os.startfile(str(target))  # type: ignore[attr-defined]
        elif sys.platform == "darwin":
            subprocess.Popen(["open", str(target)])
        else:
            subprocess.Popen(["xdg-open", str(target)])

    def _append_log(self, msg: str) -> None:
        self.log_text.config(state="normal")
        self.log_text.insert("end", msg + "\n")
        self.log_text.see("end")
        self.log_text.config(state="disabled")

    def _start_build(self) -> None:
        if self.building:
            return
        targets: List[str] = []
        if self.win_var.get():
            targets.append("windows")
        if self.and_var.get():
            targets.append("android")
        if not targets:
            return

        self.building = True
        self.cancel_event.clear()
        self.progress["value"] = 0
        self.log_text.config(state="normal")
        self.log_text.delete("1.0", "end")
        self.log_text.config(state="disabled")
        self.btn_build.config(text=self._tr("btn_building"), state="disabled")

        jar_path = Path(self.jar_var.get().strip())
        out_dir = Path(self.out_var.get().strip() or (PROJECT_ROOT / "builds"))
        godot_p = Path(self.godot_var.get().strip()) if self.godot_var.get().strip() else None
        jdk_p = Path(self.jdk_var.get().strip()) if self.jdk_var.get().strip() else None
        ff_p = Path(self.ffmpeg_var.get().strip()) if self.ffmpeg_var.get().strip() else None
        sdk_p = Path(self.sdk_var.get().strip()) if self.sdk_var.get().strip() else None

        def worker() -> None:
            from tkinter import messagebox

            try:
                res = run_build(
                    jar_path=jar_path,
                    targets=targets,
                    out_dir=out_dir,
                    godot_exe=godot_p,
                    jdk_dir=jdk_p,
                    ffmpeg_exe=ff_p,
                    android_sdk=sdk_p,
                    project_root=PROJECT_ROOT,
                    log_cb=lambda m: self.root.after(0, self._append_log, m),
                    progress_cb=lambda p, s: self.root.after(0, self._on_progress, p, s),
                    cancel_event=self.cancel_event,
                )

                def on_ok() -> None:
                    self.building = False
                    self.stage_var.set(self._tr("stage_done"))
                    self._apply_lang()
                    files_str = "\n".join(item["path"] for item in res["outputs"])
                    messagebox.showinfo(self._tr("msg_done_title"), self._tr("msg_done_body", files=files_str))

                self.root.after(0, on_ok)
            except Exception as exc:
                err_msg = str(exc)

                def on_err() -> None:
                    self.building = False
                    self._append_log(f"ERROR: {err_msg}")
                    self.stage_var.set(self._tr("stage_err"))
                    self._apply_lang()
                    messagebox.showerror(self._tr("msg_err_title"), err_msg)

                self.root.after(0, on_err)

        threading.Thread(target=worker, daemon=True).start()

    def _on_progress(self, pct: int, stage: str) -> None:
        self.progress["value"] = pct
        self.stage_var.set(f"{pct}% — {stage}")


# ---------------------------------------------------------------------------
# Entrypoint (CLI or GUI)
# ---------------------------------------------------------------------------

def _parse_targets(raw: str) -> List[str]:
    norm = raw.strip().lower()
    if norm == "both":
        return ["windows", "android"]
    out: List[str] = []
    for part in norm.split(","):
        p = part.strip()
        if p == "both":
            for x in ("windows", "android"):
                if x not in out:
                    out.append(x)
        elif p in ("windows", "android"):
            if p not in out:
                out.append(p)
        elif p:
            raise ValueError(f"Unknown target '{p}'. Use windows, android, or both.")
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description="Playman Extreme Running Remake BYOJ Builder (GUI + CLI)")
    parser.add_argument("--cli", action="store_true", help="Run in headless CLI mode instead of Tkinter GUI")
    parser.add_argument("--jar", type=Path, default=None, help="Path to 240x320 non-Nokia Playman Extreme Running JAR")
    parser.add_argument("--targets", type=str, default="both", help="Targets: windows, android, both, or windows,android")
    parser.add_argument("--out", type=Path, default=PROJECT_ROOT / "builds", help="Output directory")
    parser.add_argument("--godot", type=Path, default=None, help="Path to Godot 4.8 executable")
    parser.add_argument("--jdk", type=Path, default=None, help="Path to JDK root directory (JDK 21 preferred)")
    parser.add_argument("--ffmpeg", type=Path, default=None, help="Path to ffmpeg executable")
    parser.add_argument("--android-sdk", type=Path, default=None, help="Path to Android SDK directory")
    parser.add_argument("--keystore", type=Path, default=None, help="Custom Android release keystore (.jks)")
    parser.add_argument("--ks-alias", type=str, default=None, help="Custom keystore alias")
    parser.add_argument("--ks-pass", type=str, default=None, help="Custom keystore password")
    parser.add_argument("--reuse-audio", type=Path, default=None, help="Optional dir with pre-rendered track_00..16.ogg")
    parser.add_argument("--validate-only", action="store_true", help="Only validate --jar and print JSON result")
    args = parser.parse_args()

    if args.validate_only:
        if not args.jar:
            print("ERROR: --validate-only requires --jar", file=sys.stderr)
            return 2
        res = validate_jar(args.jar)
        print(json.dumps(res, ensure_ascii=False, indent=2))
        return 0 if res["ok"] else 2

    if args.cli:
        if not args.jar:
            print("ERROR: --cli mode requires --jar <path>", file=sys.stderr)
            return 2
        try:
            targets = _parse_targets(args.targets)
            run_build(
                jar_path=args.jar,
                targets=targets,
                out_dir=args.out,
                godot_exe=args.godot,
                jdk_dir=args.jdk,
                ffmpeg_exe=args.ffmpeg,
                android_sdk=args.android_sdk,
                keystore=args.keystore,
                ks_alias=args.ks_alias,
                ks_pass=args.ks_pass,
                reuse_audio=args.reuse_audio,
                project_root=PROJECT_ROOT,
                log_cb=print,
                progress_cb=lambda pct, msg: print(f"--- [{pct:3d}%] {msg} ---"),
            )
            return 0
        except Exception as exc:
            print(f"BUILD FAILED: {exc}", file=sys.stderr)
            return 1

    import tkinter as tk

    root = tk.Tk()
    app = PlaymanBuilderApp(root)
    if args.jar:
        app._set_jar_path(str(args.jar))
    root.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
