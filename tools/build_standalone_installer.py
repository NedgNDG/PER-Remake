#!/usr/bin/env python3
"""
Developer script: builds the zero-dependency standalone installer
PlaymanExtremeRunningRemake_Installer.exe using:
  1. Original copyright-free geometric badge icon (NO JAR sprites)
  2. Clean-room pre-exported Godot 4.8 Windows + Android shells (NO copyrighted assets!)
  3. LZMA compression of Windows engine & PCK shell
  4. PyInstaller --onefile --windowed packaging
"""

from __future__ import annotations

import argparse
import lzma
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request
import zipfile
from pathlib import Path
from typing import List, Optional

FLUIDSYNTH_URL = "https://github.com/FluidSynth/fluidsynth/releases/download/v2.6.4/fluidsynth-v2.6.4-win10-x64-cpp11.zip"
FLUIDSYNTH_FILES = ("fluidsynth.exe", "libfluidsynth-3.dll", "sndfile.dll")

SCRIPT_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = SCRIPT_DIR.parent
REPO_ROOT = PROJECT_ROOT.parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from make_icon import downsample_box, encode_png_rgba, rounded_rect_sdf, write_ico  # noqa: E402
from pack_windows import parse_pck_v4  # noqa: E402
from playman_builder import detect_environment  # noqa: E402

FORBIDDEN_MARKERS = ("raw_extracted", "track_00", "track_04", "atlas_g0", "atlas_g2")


# ---------------------------------------------------------------------------
# 100% original copyright-free geometric badge icon (orange + dark border + bolt)
# ---------------------------------------------------------------------------

def generate_clean_badge_icon(out_png: Path, out_ico: Path) -> None:
    size = 256
    rgba = bytearray(size * size * 4)
    radius = size * 0.20
    border = size * 0.055
    inner_border = size * 0.025

    for y in range(size):
        for x in range(size):
            d = rounded_rect_sdf(x + 0.5, y + 0.5, float(size), radius)
            if d > 0.5:
                continue
            idx = (y * size + x) * 4
            alpha = 255 if d < -0.5 else int(max(0.0, min(1.0, 0.5 - d)) * 255)
            if d > -border:
                col = (0x2A, 0x18, 0x15)
            elif d > -(border + inner_border):
                col = (0xFF, 0xFF, 0xFF)
            else:
                t = y / max(1, size - 1)
                col = (
                    int(0xFF * (1 - t) + 0xD8 * t),
                    int(0x52 * (1 - t) + 0x26 * t),
                    int(0x18 * (1 - t) + 0x05 * t),
                )
            rgba[idx] = col[0]
            rgba[idx + 1] = col[1]
            rgba[idx + 2] = col[2]
            rgba[idx + 3] = alpha

    # Crisp geometric forward-running bolt / double chevron emblem (original vector SDF)
    def in_poly(px: float, py: float, pts: List[tuple[float, float]]) -> bool:
        inside = False
        n = len(pts)
        j = n - 1
        for i in range(n):
            xi, yi = pts[i]
            xj, yj = pts[j]
            if ((yi > py) != (yj > py)) and (px < (xj - xi) * (py - yi) / (yj - yi + 1e-9) + xi):
                inside = not inside
            j = i
        return inside

    # Stylized energetic "bolt/runner arrow" centered in badge
    bolt = [
        (146.0, 44.0),
        (78.0, 140.0),
        (124.0, 140.0),
        (106.0, 212.0),
        (182.0, 114.0),
        (134.0, 114.0),
    ]
    sh_off = 8.0
    # Shadow pass
    for y in range(size):
        for x in range(size):
            if in_poly(x + 0.5 - sh_off, y + 0.5 - sh_off, bolt):
                idx = (y * size + x) * 4
                if rgba[idx + 3] > 0:
                    rgba[idx] = int(rgba[idx] * 0.40)
                    rgba[idx + 1] = int(rgba[idx + 1] * 0.40)
                    rgba[idx + 2] = int(rgba[idx + 2] * 0.40)
    # White foreground pass
    for y in range(size):
        for x in range(size):
            if in_poly(x + 0.5, y + 0.5, bolt):
                idx = (y * size + x) * 4
                rgba[idx] = 255
                rgba[idx + 1] = 255
                rgba[idx + 2] = 255
                rgba[idx + 3] = 255

    master_png = encode_png_rgba(size, size, rgba)
    out_png.parent.mkdir(parents=True, exist_ok=True)
    out_png.write_bytes(master_png)

    entries = []
    for s in (16, 32, 48, 64, 128, 256):
        if s == 256:
            entries.append((s, master_png))
        else:
            entries.append((s, encode_png_rgba(s, s, downsample_box(256, 256, rgba, s))))
    write_ico(str(out_ico), entries)
    print(f"[icon] Clean geometric badge generated: {out_png} + {out_ico}")


# ---------------------------------------------------------------------------
# Stage clean-room Godot project & export asset-less shells
# ---------------------------------------------------------------------------

def stage_clean_project(staging: Path, clean_png: Path, clean_ico: Path, jdk_dir: Path) -> None:
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True, exist_ok=True)

    shutil.copy2(PROJECT_ROOT / "project.godot", staging / "project.godot")
    shutil.copytree(PROJECT_ROOT / "scenes", staging / "scenes")
    shutil.copytree(PROJECT_ROOT / "scripts", staging / "scripts")
    shutil.copytree(PROJECT_ROOT / "assets" / "locales", staging / "assets" / "locales")
    fonts_dst = staging / "assets" / "fonts"
    fonts_dst.mkdir(parents=True, exist_ok=True)
    shutil.copy2(PROJECT_ROOT / "assets" / "fonts" / "playman_bold.ttf", fonts_dst / "playman_bold.ttf")

    shutil.copy2(clean_png, staging / "assets" / "icon.png")
    shutil.copy2(clean_ico, staging / "assets" / "icon.ico")

    # Generate throwaway keystore strictly for Godot's Android template export step
    ks_path = staging / ".tmp_ks" / "shell.jks"
    ks_path.parent.mkdir(parents=True, exist_ok=True)
    keytool = jdk_dir / "bin" / ("keytool.exe" if os.name == "nt" else "keytool")
    subprocess.run(
        [
            str(keytool),
            "-genkeypair",
            "-keystore",
            str(ks_path),
            "-alias",
            "shell",
            "-keyalg",
            "RSA",
            "-keysize",
            "2048",
            "-validity",
            "365",
            "-storepass",
            "shell_temp_pass",
            "-keypass",
            "shell_temp_pass",
            "-dname",
            "CN=Shell, O=Build, C=US",
        ],
        check=True,
    )

    tpl = (PROJECT_ROOT / "export_presets.template.cfg").read_text(encoding="utf-8")
    # Split Windows & Android presets cleanly: Windows MUST have embed_pck=false!
    tpl = tpl.replace("binary_format/embed_pck=true", "binary_format/embed_pck=false")
    tpl = (
        tpl.replace("__KEYSTORE_PATH__", ks_path.resolve().as_posix())
        .replace("__KEYSTORE_USER__", "shell")
        .replace("__KEYSTORE_PASS__", "shell_temp_pass")
    )
    (staging / "export_presets.cfg").write_text(tpl, encoding="utf-8")
    print(f"[stage] Clean-room Godot project staged at {staging}")


def audit_shell_pck(pck_path: Path) -> None:
    _, _, _, entries = parse_pck_v4(pck_path.read_bytes())
    bad = [p for p, _, _ in entries if any(m in p.lower() for m in FORBIDDEN_MARKERS)]
    if bad:
        raise RuntimeError(f"SECURITY AUDIT FAILED! Forbidden assets in shell PCK: {bad}")
    print(f"[audit] shell_windows.pck OK ({len(entries)} clean entries, 0 copyrighted assets)")


def audit_shell_apk(apk_path: Path) -> None:
    with zipfile.ZipFile(apk_path, "r") as z:
        names = z.namelist()
    bad = [n for n in names if any(m in n.lower() for m in FORBIDDEN_MARKERS)]
    if bad:
        raise RuntimeError(f"SECURITY AUDIT FAILED! Forbidden assets in shell APK: {bad}")
    print(f"[audit] shell_android.apk OK ({len(names)} clean entries, 0 copyrighted assets)")


def ensure_fluidsynth_runtime() -> List[Path]:
    fs_root = PROJECT_ROOT / "builds" / "_fluidsynth"
    fs_root.mkdir(parents=True, exist_ok=True)
    found_exe = next(fs_root.rglob("fluidsynth.exe"), None)
    if found_exe is None:
        zpath = fs_root / "fluidsynth-v2.6.4-win10-x64-cpp11.zip"
        if not zpath.is_file():
            print(f"[audio] Downloading FluidSynth v2.6.4 from {FLUIDSYNTH_URL}...")
            urllib.request.urlretrieve(FLUIDSYNTH_URL, zpath)
        with zipfile.ZipFile(zpath, "r") as zf:
            zf.extractall(fs_root)
        found_exe = next(fs_root.rglob("fluidsynth.exe"), None)
    if found_exe is None:
        raise RuntimeError(f"fluidsynth.exe not found in {fs_root}")
    bin_dir = found_exe.parent
    files: List[Path] = []
    for name in FLUIDSYNTH_FILES:
        p = bin_dir / name
        if not p.is_file():
            raise RuntimeError(f"Missing FluidSynth runtime file: {p}")
        files.append(p)
    for lic in sorted(fs_root.rglob("*")):
        if lic.is_file() and lic.name.upper().startswith(("LICENSE", "COPYING")):
            files.append(lic)
            break
    print(f"[audio] Bundling FluidSynth v2.6.4 runtime ({sum(f.stat().st_size for f in files) / 1e6:.2f} MB uncompressed)")
    return files


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Build PlaymanExtremeRunningRemake_Installer.exe")
    parser.add_argument("--reuse-shells", action="store_true", help="Reuse existing builds/_shells artifacts")
    parser.add_argument("--ci", action="store_true", help="CI mode: keep output strictly inside builds/installer/")
    parser.add_argument("--out", type=Path, default=None, help="Optional extra destination path for the built installer EXE")
    return parser.parse_args(argv)


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    reuse_shells = args.reuse_shells
    shells_dir = PROJECT_ROOT / "builds" / "_shells"
    inst_dir = PROJECT_ROOT / "builds" / "installer"
    if not reuse_shells:
        env = detect_environment()
        godot_exe = env["godot"]
        jdk_dir = env["jdk"]
        sdk_dir = env["android_sdk"]
        if not godot_exe or not jdk_dir or not sdk_dir:
            raise RuntimeError(f"Missing dev toolchain: godot={godot_exe}, jdk={jdk_dir}, sdk={sdk_dir}")
        if not env["templates"]["windows"] or not env["templates"]["android"]:
            raise RuntimeError("Missing Godot 4.8 Windows or Android export templates.")
        if shells_dir.exists():
            shutil.rmtree(shells_dir)
        shells_dir.mkdir(parents=True, exist_ok=True)
        run_env = os.environ.copy()
        run_env["JAVA_HOME"] = str(jdk_dir)
        run_env["PATH"] = str(jdk_dir / "bin") + os.pathsep + run_env.get("PATH", "")
        run_env["ANDROID_HOME"] = str(sdk_dir)
        run_env["ANDROID_SDK_ROOT"] = str(sdk_dir)
    inst_dir.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="playman_shell_stage_") as td:
        td_path = Path(td)
        clean_png = td_path / "shell_icon.png"
        clean_ico = td_path / "shell_icon.ico"
        generate_clean_badge_icon(clean_png, clean_ico)

        win_exe_xz = shells_dir / "shell_windows.exe.xz"
        win_pck_xz = shells_dir / "shell_windows.pck.xz"
        and_apk = shells_dir / "shell_android.apk"

        if not reuse_shells:
            staging = td_path / "proj"
            stage_clean_project(staging, clean_png, clean_ico, jdk_dir)

            print("[export] Importing clean-room project in Godot 4.8...")
            subprocess.run(
                [str(godot_exe), "--headless", "--path", str(staging), "--import"],
                check=True,
                env=run_env,
            )

            win_exe = shells_dir / "shell_windows.exe"
            win_pck = shells_dir / "shell_windows.pck"

            print("[export] Exporting asset-less Windows shell (embed_pck=false)...")
            subprocess.run(
                [str(godot_exe), "--headless", "--path", str(staging), "--export-release", "Windows Desktop", str(win_exe)],
                check=True,
                env=run_env,
            )
            if not win_exe.is_file() or not win_pck.is_file():
                raise RuntimeError("Godot did not produce shell_windows.exe + shell_windows.pck")

            print("[export] Exporting asset-less Android shell...")
            subprocess.run(
                [str(godot_exe), "--headless", "--path", str(staging), "--export-release", "Android", str(and_apk)],
                check=True,
                env=run_env,
            )
            if not and_apk.is_file():
                raise RuntimeError("Godot did not produce shell_android.apk")

            # Strict clean-room audit
            audit_shell_pck(win_pck)
            audit_shell_apk(and_apk)

            # Compress Windows engine & PCK with LZMA for compact single-file installer
            print("[pack] Compressing Windows shells with LZMA...")
            win_exe_xz.write_bytes(lzma.compress(win_exe.read_bytes(), preset=6))
            win_pck_xz.write_bytes(lzma.compress(win_pck.read_bytes(), preset=6))
            win_exe.unlink()
            win_pck.unlink()
        else:
            audit_shell_apk(and_apk)
        print(
            f"[pack] shell_windows.exe.xz: {win_exe_xz.stat().st_size / 1e6:.2f} MB | "
            f"shell_windows.pck.xz: {win_pck_xz.stat().st_size / 1e6:.2f} MB | "
            f"shell_android.apk: {and_apk.stat().st_size / 1e6:.2f} MB"
        )

        fs_files = ensure_fluidsynth_runtime()

        # Run PyInstaller --onefile --windowed
        print("[pyinstaller] Building PlaymanExtremeRunningRemake_Installer.exe...")
        pyi_work = td_path / "pyi_work"
        pyi_spec = td_path / "pyi_spec"
        fs_add_data: List[str] = []
        for fpath in fs_files:
            fs_add_data.extend(["--add-data", f"{fpath};fluidsynth"])
        cmd = [
            sys.executable,
            "-m",
            "PyInstaller",
            "--noconfirm",
            "--clean",
            "--onefile",
            "--windowed",
            "--name",
            "PlaymanExtremeRunningRemake_Installer",
            "--icon",
            str(clean_ico),
            "--distpath",
            str(inst_dir),
            "--workpath",
            str(pyi_work),
            "--specpath",
            str(pyi_spec),
            "--paths",
            str(SCRIPT_DIR),
            "--add-data",
            f"{win_exe_xz};shells",
            "--add-data",
            f"{win_pck_xz};shells",
            "--add-data",
            f"{and_apk};shells",
            *fs_add_data,
            "--collect-data",
            "_soundfile_data",
            "--hidden-import",
            "soundfile",
            "--hidden-import",
            "_soundfile_data",
            "--hidden-import",
            "cryptography",
            "--hidden-import",
            "numpy",
            "--hidden-import",
            "extract_from_jar",
            "--hidden-import",
            "make_icon",
            "--hidden-import",
            "midi_synth",
            "--hidden-import",
            "pack_windows",
            "--hidden-import",
            "pack_android",
            "--exclude-module",
            "imageio_ffmpeg",
            "--exclude-module",
            "pygame",
            "--exclude-module",
            "IPython",
            "--exclude-module",
            "androguard",
            "--exclude-module",
            "matplotlib",
            "--exclude-module",
            "scipy",
            "--exclude-module",
            "pandas",
            "--exclude-module",
            "pytest",
            "--exclude-module",
            "sqlalchemy",
            "--exclude-module",
            "lxml",
            "--exclude-module",
            "alembic",
            "--exclude-module",
            "jedi",
            "--exclude-module",
            "pygments",
            "--exclude-module",
            "prompt_toolkit",
            str(SCRIPT_DIR / "standalone_installer.py"),
        ]
        subprocess.run(cmd, check=True)

    final_exe = inst_dir / "PlaymanExtremeRunningRemake_Installer.exe"
    if not final_exe.is_file():
        raise RuntimeError(f"PyInstaller failed to produce {final_exe}")

    print(f"\nSUCCESS: {final_exe} ({final_exe.stat().st_size / (1024 * 1024):.2f} MB)")

    def _copy_with_retry(src: Path, dst: Path, retries: int = 12, delay: float = 0.4) -> None:
        for attempt in range(retries):
            try:
                shutil.copy2(src, dst)
                return
            except PermissionError:
                if attempt + 1 >= retries:
                    raise
                time.sleep(delay)

    if args.out is not None:
        out_path = args.out.resolve()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        _copy_with_retry(final_exe, out_path)
        print(f"Copied to: {out_path}")
    elif not args.ci:
        if (REPO_ROOT / "Playman_Extreme_Running_240.jar").is_file():
            root_copy = REPO_ROOT / "PlaymanExtremeRunningRemake_Installer.exe"
            _copy_with_retry(final_exe, root_copy)
            print(f"Copied to: {root_copy}")
        backup_copy = REPO_ROOT / "backups" / "v1.0.0_remake" / "PlaymanExtremeRunningRemake_Installer_v1.0.0.exe"
        if backup_copy.parent.is_dir():
            _copy_with_retry(final_exe, backup_copy)
            print(f"Copied to: {backup_copy}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
