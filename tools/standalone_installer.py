#!/usr/bin/env python3
"""
Playman Extreme Running Remake — Standalone Zero-Dependency Installer (GUI + CLI).

Requires ONLY a legal non-Nokia 240x320 Playman Extreme Running JAR (any localization).
Needs ZERO Godot, ZERO Android SDK, ZERO JDK, ZERO FFmpeg, and ZERO Python installed!

All extraction, icon generation, gm.dls MIDI->OGG synthesis, Windows PCK v4
merging + PE icon patching, and Android APK injection + zipalign + v1/v2 signing
run 100% locally inside this single executable.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import struct
import subprocess
import sys
import tempfile
import threading
import zipfile
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

# Ensure sibling modules are importable both from source and PyInstaller frozen exe
if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
    BUNDLE_DIR = Path(sys._MEIPASS)
    SHELLS_DIR = BUNDLE_DIR / "shells"
    DEFAULT_OUT_BASE = Path(sys.executable).resolve().parent
else:
    SCRIPT_DIR = Path(__file__).resolve().parent
    if str(SCRIPT_DIR) not in sys.path:
        sys.path.insert(0, str(SCRIPT_DIR))
    BUNDLE_DIR = SCRIPT_DIR.parent
    SHELLS_DIR = BUNDLE_DIR / "builds" / "_shells"
    DEFAULT_OUT_BASE = BUNDLE_DIR / "builds" / "standalone_out"

from extract_from_jar import (  # noqa: E402
    Reader,
    decode_rgba,
    pack_shelf_atlas,
    parse_palettes,
    transform_rgba,
    unpack_district_map,
    unpack_ints,
    unpack_shorts,
    validate_jar,
    write_png_rgba,
)
from make_icon import (  # noqa: E402
    build_android_icon_webps,
    downsample_box,
    encode_png_rgba,
    read_png_rgba,
    render_icon,
    write_ico,
)
from midi_synth import render_all_tracks_to_ogg  # noqa: E402
from pack_android import build_android_apk  # noqa: E402
from pack_windows import build_windows_exe  # noqa: E402

EXE_NAME = "PlaymanExtremeRunningRemake.exe"
APK_NAME = "PlaymanExtremeRunningRemake.apk"
MIN_OUTPUT_BYTES = 10 * 1024 * 1024


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------------------
# In-process asset extraction + icon generation (pure Python)
# ---------------------------------------------------------------------------

def _extract_jar_assets_to_dict(
    jar_path: Path,
    tmp_dir: Path,
    log_cb: Callable[[str], None],
    progress_cb: Optional[Callable[[int, str], None]] = None,
) -> Tuple[Dict[str, bytes], bytes]:
    """
    Extract all game data from the validated 240x320 non-Nokia JAR into a dict of
    res://-relative paths -> bytes, plus ICO bytes for Windows executable patching.
    """
    raw_dir = tmp_dir / "assets" / "raw_extracted"
    sprites_dir = raw_dir / "sprites"
    meta_dir = raw_dir / "meta"
    scenes_dir = raw_dir / "scenes_k"
    levels_dir = raw_dir / "levels"
    audio_dir = tmp_dir / "assets" / "audio"
    for d in (sprites_dir, meta_dir, scenes_dir, levels_dir, audio_dir):
        d.mkdir(parents=True, exist_ok=True)

    extra_files: Dict[str, bytes] = {}

    with zipfile.ZipFile(jar_path, "r") as zf:
        # 1. Original icon (stored as reference)
        icon_orig = zf.read("i.png")
        (raw_dir / "icon.png").write_bytes(icon_orig)

        # 2. Metadata file 'i'
        i_data = zf.read("i")
        audio_flags = list(i_data[:17])
        a_s = list(struct.unpack_from(">593h", i_data, 17))
        d_i = list(struct.unpack_from(">175i", i_data, 17 + 593 * 2))
        pack_slots = a_s[35:45]

        # 3. Palettes 'p' and sprite packs 'g0..g8'
        palettes = parse_palettes(zf.read("p"))
        slot_count = pack_slots[-1]
        slots_meta: Dict[str, dict] = {}
        transform_codes = [0] * slot_count
        atlases_meta: Dict[str, dict] = {}
        total_base = 0
        total_rgba_base = 0

        for pack_idx in range(9):
            start_slot = pack_slots[pack_idx]
            end_slot = pack_slots[pack_idx + 1]
            r = Reader(zf.read(f"g{pack_idx}"))
            slot = start_slot
            pack_items: List[Tuple[int, int, int, bytes]] = []
            pack_base = 0

            while slot < end_slot:
                w = r.read_u16()
                h = r.read_u16()
                pal = r.read_u8()
                is_rgba = pal == 255
                byte_len = (w * 4 if is_rgba else w) * h
                pixels = r.read_bytes(byte_len)
                base_rgba = decode_rgba(pixels, w, h, pal, palettes)
                base_slot = slot

                pack_items.append((slot, w, h, base_rgba))
                slots_meta[str(slot)] = {
                    "pack": pack_idx,
                    "w": w,
                    "h": h,
                    "is_rgba": is_rgba,
                    "base_slot": base_slot,
                    "transform_code": 0,
                }
                pack_base += 1
                total_base += 1
                if is_rgba:
                    total_rgba_base += 1

                extra_count = r.read_u8() & 0x0F
                if extra_count > 0:
                    codes = [r.read_i8() for _ in range(extra_count)]
                    for code in codes:
                        tr_rgba, tw, th = transform_rgba(base_rgba, w, h, code)
                        next_slot = slot + 1
                        pack_items.append((next_slot, tw, th, tr_rgba))
                        transform_codes[slot] = code
                        slots_meta[str(next_slot)] = {
                            "pack": pack_idx,
                            "w": tw,
                            "h": th,
                            "is_rgba": is_rgba,
                            "base_slot": base_slot,
                            "transform_code": code,
                        }
                        slot = next_slot
                    transform_codes[slot] = 15
                slot += 1

            atlas_w, atlas_h, atlas_rgba, placements = pack_shelf_atlas(pack_items, max_width=1024, padding=1)
            atlas_file = f"atlas_g{pack_idx}.png"
            atlas_path = sprites_dir / atlas_file
            write_png_rgba(atlas_path, atlas_w, atlas_h, atlas_rgba)
            extra_files[f"assets/raw_extracted/sprites/{atlas_file}"] = atlas_path.read_bytes()

            atlases_meta[str(pack_idx)] = {
                "file": atlas_file,
                "w": atlas_w,
                "h": atlas_h,
                "slot_count": len(pack_items),
                "base_count": pack_base,
            }
            for s_idx, (px, py, pw, ph) in placements.items():
                slots_meta[str(s_idx)]["x"] = px
                slots_meta[str(s_idx)]["y"] = py
                slots_meta[str(s_idx)]["w"] = pw
                slots_meta[str(s_idx)]["h"] = ph

        for s_idx in range(slot_count):
            slots_meta[str(s_idx)]["next_transform_code"] = transform_codes[s_idx]

        sprite_id_to_variants: Dict[str, Dict[str, int]] = {}
        prev_slot = -1
        for sid in range(548):
            base = a_s[45 + sid]
            if base < prev_slot or base < 0 or base >= slot_count:
                break
            prev_slot = base
            variants: Dict[str, int] = {"0": base}
            cur = base
            while cur < slot_count:
                tcode = transform_codes[cur]
                if tcode == 15 or tcode == 0:
                    break
                cur += 1
                variants[str(tcode)] = cur
            sprite_id_to_variants[str(sid)] = variants

        manifest = {
            "source_jar": jar_path.name,
            "slot_count": slot_count,
            "base_count": total_base,
            "rgba_base_count": total_rgba_base,
            "sprite_id_count": len(sprite_id_to_variants),
            "pack_slots": pack_slots,
            "atlases": atlases_meta,
            "slots": slots_meta,
            "sprite_id_to_variants": sprite_id_to_variants,
        }
        manifest_bytes = json.dumps(manifest, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        extra_files["assets/raw_extracted/sprites/sprites_manifest.json"] = manifest_bytes
        log_cb(f"[extract] 9 sprite atlases ({slot_count} slots, {len(sprite_id_to_variants)} sprite IDs)")

        # 4. b0, b1, b2 tables
        b_files = [zf.read("b0"), zf.read("b1"), zf.read("b2")]
        b0, b1, b2 = b_files
        i_a1_i_flat = unpack_ints(b1, 0, 9464)
        moves_169x14 = [i_a1_i_flat[m * 14 : (m + 1) * 14] for m in range(169)]
        game_tables = {
            "i": {"audio_flags": audio_flags, "a_s": a_s, "d_i": d_i},
            "b0": {
                "header_chunk0": list(b0[0:51]),
                "header_chunk1": list(b0[51:62]),
                "i_a1_s": unpack_shorts(b0, 62, 120),
                "j_a1_s": unpack_shorts(b0, 182, 3704),
            },
            "b1": {
                "I_a1_i": moves_169x14,
                "h_a1_s": unpack_shorts(b1, 9464, 1210),
                "F_a1_i": unpack_ints(b1, 10674, 48),
                "A_a1_i": unpack_ints(b1, 10722, 256),
                "B_a1_i": unpack_ints(b1, 10978, 968),
                "G_a1_i": unpack_ints(b1, 11946, 72),
                "C_a1_i": unpack_ints(b1, 12018, 72),
                "D_a1_i": unpack_ints(b1, 12090, 16),
                "E_a1_i": unpack_ints(b1, 12106, 32),
                "H_a1_i": unpack_ints(b1, 12138, 108),
                "M_a1_i": unpack_ints(b1, 12246, 80),
            },
        }
        extra_files["assets/raw_extracted/meta/game_tables.json"] = json.dumps(
            game_tables, ensure_ascii=False, separators=(",", ":")
        ).encode("utf-8")

        # 5. k0..k13 scene arrays
        for k_idx in range(14):
            k_bytes = zf.read(f"k{k_idx}")
            n_shorts = len(k_bytes) // 2
            shorts = list(struct.unpack(f">{n_shorts}h", k_bytes))
            extra_files[f"assets/raw_extracted/scenes_k/k{k_idx:02d}.json"] = json.dumps(
                {"pack": k_idx, "length": n_shorts, "shorts": shorts}, separators=(",", ":")
            ).encode("utf-8")

        # 6. 12 districts
        z_a1_i = unpack_ints(b2, 16906, 1344)
        districts_summary: List[dict] = []
        total_missions = 0
        total_flags = 0

        for dist_id in range(12):
            rec = z_a1_i[dist_id * 28 : (dist_id + 1) * 28]
            name_string_id = rec[0]
            level_chunk_idx = rec[1]
            mission_count = rec[2]
            mode_bits = rec[3]
            mission_modes = [(mode_bits >> (m * 4)) & 0xF for m in range(mission_count)]
            sprint_time_ms = rec[4]
            flag_time_ms = rec[5]
            bot_chunk_idx = rec[6]
            bot_param = rec[7]
            unlock_missions = rec[8]
            k_pack = rec[9]
            k_shorts = rec[10]
            scene_root = rec[11]
            theme_id = rec[12]

            lv_b, lv_off, lv_len = d_i[55 + level_chunk_idx * 3 : 55 + level_chunk_idx * 3 + 3]
            lv_shorts = unpack_shorts(b_files[lv_b], lv_off, lv_len)
            width, height, tiles, missions = unpack_district_map(lv_shorts, mission_modes)

            bot_bytes: List[int] = []
            if bot_chunk_idx != -1:
                bb, boff, blen = d_i[55 + bot_chunk_idx * 3 : 55 + bot_chunk_idx * 3 + 3]
                bot_bytes = list(b_files[bb][boff : boff + blen])

            dist_flags = sum(len(m["flags"]) for m in missions)
            total_missions += mission_count
            total_flags += dist_flags

            dist_obj = {
                "id": dist_id,
                "name_string_id": name_string_id,
                "level_chunk_idx": level_chunk_idx,
                "mission_count": mission_count,
                "mission_modes": mission_modes,
                "sprint_time_ms": sprint_time_ms,
                "flag_time_ms": flag_time_ms,
                "bot_chunk_idx": bot_chunk_idx,
                "bot_param": bot_param,
                "unlock_missions": unlock_missions,
                "k_pack": k_pack,
                "k_shorts": k_shorts,
                "scene_root": scene_root,
                "theme_id": theme_id,
                "raw_z_a1_i": rec,
                "width": width,
                "height": height,
                "tiles": tiles,
                "missions": missions,
                "bot_bytes": bot_bytes,
            }
            extra_files[f"assets/raw_extracted/levels/district_{dist_id:02d}.json"] = json.dumps(
                dist_obj, ensure_ascii=False, separators=(",", ":")
            ).encode("utf-8")
            districts_summary.append({
                "id": dist_id,
                "file": f"district_{dist_id:02d}.json",
                "name_string_id": name_string_id,
                "width": width,
                "height": height,
                "mission_count": mission_count,
                "mission_modes": mission_modes,
                "flag_count": dist_flags,
                "bot_bytes_len": len(bot_bytes),
                "k_pack": k_pack,
                "k_shorts": k_shorts,
                "scene_root": scene_root,
                "theme_id": theme_id,
                "unlock_missions": unlock_missions,
            })

        extra_files["assets/raw_extracted/levels/districts.json"] = json.dumps(
            {
                "total_districts": 12,
                "total_missions": total_missions,
                "total_flags": total_flags,
                "districts": districts_summary,
            },
            ensure_ascii=False,
            indent=2,
        ).encode("utf-8")
        log_cb(f"[extract] 12 districts, {total_missions} missions, {total_flags} flags, 14 k-packs")

        # 7. Generate Playman icon (PNG + multi-size ICO) from extracted sid 159
        slot_159 = sprite_id_to_variants["159"]["0"]
        sm = slots_meta[str(slot_159)]
        sx, sy, sw, sh = sm["x"], sm["y"], sm["w"], sm["h"]
        aw, _ah, apx = read_png_rgba(str(sprites_dir / "atlas_g2.png"))
        head_px = bytearray(sw * sh * 4)
        for y in range(sh):
            for x in range(sw):
                si = ((sy + y) * aw + (sx + x)) * 4
                di = (y * sw + x) * 4
                head_px[di : di + 4] = apx[si : si + 4]
        master_rgba = render_icon(256, sw, sh, head_px)
        master_png = encode_png_rgba(256, 256, master_rgba)
        entries = []
        for s in (16, 32, 48, 64, 128, 256):
            if s == 256:
                entries.append((s, master_png))
            else:
                entries.append((s, encode_png_rgba(s, s, downsample_box(256, 256, master_rgba, s))))
        ico_path = tmp_dir / "icon.ico"
        write_ico(str(ico_path), entries)
        ico_bytes = ico_path.read_bytes()
        extra_files["assets/icon.png"] = master_png
        android_icons = build_android_icon_webps(sw, sh, head_px)
        log_cb(f"[icon] Generated Playman icon (icon.png + multi-size icon.ico + {len(android_icons)} Android WebP icons)")

        # 8. Synthesize 17 MIDI tracks -> OGG Vorbis (pure Python + NumPy + gm.dls)
        s_data = zf.read("s")
        def _audio_prog(cur: int, total: int) -> None:
            if progress_cb:
                progress_cb(25 + int(35 * cur / total), f"Audio {cur}/{total}...")
        render_all_tracks_to_ogg(s_data, d_i, audio_dir, log_cb=log_cb, progress_cb=_audio_prog)
        for idx in range(17):
            fn = f"track_{idx:02d}.ogg"
            extra_files[f"assets/audio/{fn}"] = (audio_dir / fn).read_bytes()

    return extra_files, ico_bytes, android_icons


# ---------------------------------------------------------------------------
# Full standalone build pipeline
# ---------------------------------------------------------------------------

def run_standalone_build(
    jar_path: Path,
    targets: List[str],
    out_dir: Path,
    shells_dir: Path = SHELLS_DIR,
    log_cb: Callable[[str], None] = print,
    progress_cb: Optional[Callable[[int, str], None]] = None,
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
        raise ValueError("Select at least one platform (windows or android).")

    need_win = "windows" in norm_targets
    need_android = "android" in norm_targets

    shell_exe_xz = shells_dir / "shell_windows.exe.xz"
    shell_pck_xz = shells_dir / "shell_windows.pck.xz"
    shell_apk = shells_dir / "shell_android.apk"
    if need_win and (not shell_exe_xz.is_file() or not shell_pck_xz.is_file()):
        raise FileNotFoundError(f"Bundled Windows shell missing in {shells_dir}")
    if need_android and not shell_apk.is_file():
        raise FileNotFoundError(f"Bundled Android shell missing in {shells_dir}")

    report(5, "Checking JAR...")
    log_cb(f"[1/4] Validating JAR: {jar_path}")
    val = validate_jar(jar_path)
    if not val["ok"]:
        raise ValueError(f"{val['error_ru']} / {val['error_en']}")
    info = val["info"]
    log_cb(
        f"[validate] OK — {info.get('resolution')} | {info.get('slot_count')} sprites | "
        f"{info.get('midi_tracks')} MIDI tracks | MIDlet: {info.get('midlet_name', 'Playman')}"
    )

    report(15, "Extracting assets & rendering audio...")
    log_cb("[2/4] Extracting assets from JAR & synthesizing 17 OGG tracks...")
    with tempfile.TemporaryDirectory(prefix="playman_build_") as td:
        extra_files, ico_bytes, android_icons = _extract_jar_assets_to_dict(jar_path, Path(td), log_cb, progress_cb=progress_cb)

    out_dir.mkdir(parents=True, exist_ok=True)
    outputs: List[Dict[str, Any]] = []

    if need_win:
        report(65, "Building Windows (.exe)...")
        log_cb("[3/4] Packing Windows executable...")
        win_out = out_dir / EXE_NAME
        build_windows_exe(shell_exe_xz, shell_pck_xz, extra_files, ico_bytes, win_out, log_cb=log_cb)
        if not win_out.is_file() or win_out.stat().st_size < MIN_OUTPUT_BYTES:
            raise RuntimeError(f"Windows output invalid: {win_out}")
        sz = win_out.stat().st_size
        dig = sha256_file(win_out)
        log_cb(f"[windows] SHA256={dig}")
        outputs.append({"target": "windows", "path": str(win_out), "size": sz, "sha256": dig})
    else:
        log_cb("[3/4] Skipping Windows build (not selected).")

    if need_android:
        report(82, "Building & signing Android (.apk)...")
        log_cb("[4/4] Packing, zipaligning & signing Android APK (v1 + v2)...")
        apk_out = out_dir / APK_NAME
        build_android_apk(shell_apk, extra_files, apk_out, log_cb=log_cb, icon_webps=android_icons)
        if not apk_out.is_file() or apk_out.stat().st_size < MIN_OUTPUT_BYTES:
            raise RuntimeError(f"Android output invalid: {apk_out}")
        sz = apk_out.stat().st_size
        dig = sha256_file(apk_out)
        log_cb(f"[android] SHA256={dig}")
        outputs.append({"target": "android", "path": str(apk_out), "size": sz, "sha256": dig})
    else:
        log_cb("[4/4] Skipping Android build (not selected).")

    report(100, "Done!")
    log_cb("=== DONE ===")
    for item in outputs:
        log_cb(f"  [{item['target'].upper()}] {item['path']} ({item['size'] / (1024 * 1024):.2f} MB)")
    return {"ok": True, "outputs": outputs, "jar_info": info}


# ---------------------------------------------------------------------------
# Clean 3-step Playman-themed Tkinter GUI (RU / EN)
# ---------------------------------------------------------------------------

STRINGS: Dict[str, Dict[str, str]] = {
    "ru": {
        "title": "Playman Extreme Running Remake — Установщик v1.0.1",
        "header_title": "PLAYMAN EXTREME RUNNING REMAKE",
        "header_sub": "Автономный установщик • Godot, Android SDK и Java не требуются",
        "lang_btn": "EN",
        "sec_jar": "Шаг 1. Укажите оригинальный JAR игры (240×320, не Nokia, любой язык)",
        "browse": "Обзор...",
        "jar_empty": "Выберите файл .jar оригинальной игры (240×320, версия не для Nokia).",
        "jar_ok": "✓ Подходит: {res} • {slots} спрайтов • 12 районов • {midi} MIDI • {name}",
        "jar_bad": "✗ {err}",
        "sec_targets": "Шаг 2. Выберите, что собрать и куда сохранить",
        "chk_win": "Windows (.exe, 64-bit)",
        "chk_and": "Android (.apk, готовый к установке)",
        "out_label": "Папка:",
        "sec_build": "Шаг 3. Сборка игры",
        "btn_build": "Собрать игру",
        "btn_building": "Собираем...",
        "btn_open": "Открыть папку",
        "stage_idle": "Готово к сборке.",
        "stage_done": "Игра успешно собрана!",
        "stage_err": "Ошибка сборки.",
        "dlg_jar": "Выберите Playman Extreme Running 240×320 (.jar)",
        "dlg_dir": "Выберите папку для сохранения",
        "msg_done_title": "Готово!",
        "msg_done_body": "Игра успешно собрана!\n\n{files}",
        "msg_err_title": "Ошибка",
    },
    "en": {
        "title": "Playman Extreme Running Remake — Installer v1.0.1",
        "header_title": "PLAYMAN EXTREME RUNNING REMAKE",
        "header_sub": "Standalone Installer • No Godot, Android SDK, or Java required",
        "lang_btn": "RU",
        "sec_jar": "Step 1. Select the original game JAR (240×320, non-Nokia, any language)",
        "browse": "Browse...",
        "jar_empty": "Choose the original .jar file (non-Nokia 240×320 edition).",
        "jar_ok": "✓ Valid: {res} • {slots} sprites • 12 districts • {midi} MIDI • {name}",
        "jar_bad": "✗ {err}",
        "sec_targets": "Step 2. Choose platforms & output folder",
        "chk_win": "Windows (.exe, 64-bit)",
        "chk_and": "Android (.apk, ready to install)",
        "out_label": "Folder:",
        "sec_build": "Step 3. Build game",
        "btn_build": "Build Game",
        "btn_building": "Building...",
        "btn_open": "Open Folder",
        "stage_idle": "Ready to build.",
        "stage_done": "Game built successfully!",
        "stage_err": "Build failed.",
        "dlg_jar": "Select Playman Extreme Running 240×320 (.jar)",
        "dlg_dir": "Select Output Folder",
        "msg_done_title": "Done!",
        "msg_done_body": "Game built successfully!\n\n{files}",
        "msg_err_title": "Error",
    },
}


class StandaloneInstallerApp:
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

        self.jar_var = tk.StringVar()
        self.out_var = tk.StringVar(value=str(DEFAULT_OUT_BASE / "PlaymanExtremeRunningRemake"))
        self.win_var = tk.BooleanVar(value=True)
        self.and_var = tk.BooleanVar(value=True)
        self.stage_var = tk.StringVar()

        self._configure_window()
        self._configure_styles()
        self._build_ui()
        self._autodetect_jar()
        self._apply_lang()

    def _tr(self, key: str, **kwargs: Any) -> str:
        text = STRINGS[self.lang][key]
        return text.format(**kwargs) if kwargs else text

    def _configure_window(self) -> None:
        self.root.configure(bg=self.BG)
        self.root.geometry("760x580")
        self.root.minsize(660, 500)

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
        card.pack(fill="x", padx=16, pady=(0, 12))
        hdr = tk.Label(card, bg=self.CARD, fg=self.ORANGE, font=("Segoe UI", 10, "bold"), anchor="w")
        hdr.pack(fill="x", padx=14, pady=(10, 6))
        body = tk.Frame(card, bg=self.CARD)
        body.pack(fill="x", padx=14, pady=(0, 12))
        return hdr, body

    def _make_btn(self, parent: Any, text: str, cmd: Callable[[], None], primary: bool = False, width: int = 0) -> Any:
        bg = self.ORANGE if primary else "#34363E"
        abg = self.ORANGE_HOVER if primary else "#444752"
        kw: Dict[str, Any] = {
            "text": text,
            "command": cmd,
            "bg": bg,
            "fg": "#FFFFFF" if primary else self.FG,
            "activebackground": abg,
            "activeforeground": "#FFFFFF",
            "relief": "flat",
            "bd": 0,
            "cursor": "hand2",
            "font": ("Segoe UI", 10 if primary else 9, "bold" if primary else "normal"),
            "padx": 16 if primary else 10,
            "pady": 8 if primary else 5,
        }
        if width:
            kw["width"] = width
        return self.tk.Button(parent, **kw)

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

        # Header
        header = tk.Frame(self.root, bg="#141417", height=68)
        header.pack(fill="x", pady=(0, 14))
        tk.Frame(header, bg=self.ORANGE, width=6).pack(side="left", fill="y")
        tbox = tk.Frame(header, bg="#141417")
        tbox.pack(side="left", fill="both", expand=True, padx=14, pady=10)
        self.lbl_title = tk.Label(tbox, bg="#141417", fg=self.FG, font=("Segoe UI", 14, "bold"), anchor="w")
        self.lbl_title.pack(fill="x")
        self.lbl_sub = tk.Label(tbox, bg="#141417", fg=self.MUTED, font=("Segoe UI", 9), anchor="w")
        self.lbl_sub.pack(fill="x")
        self.btn_lang = self._make_btn(header, "EN", self._toggle_lang, width=4)
        self.btn_lang.pack(side="right", padx=14, pady=16)

        # Card 1: JAR
        self.hdr_jar, jar_body = self._make_card(self.root)
        jrow = tk.Frame(jar_body, bg=self.CARD)
        jrow.pack(fill="x")
        self.ent_jar = self._make_entry(jrow, self.jar_var)
        self.ent_jar.pack(side="left", fill="x", expand=True, ipady=4)
        self.ent_jar.bind("<FocusOut>", lambda _e: self._validate_current_jar())
        self.ent_jar.bind("<Return>", lambda _e: self._validate_current_jar())
        self.btn_jar = self._make_btn(jrow, "", self._browse_jar)
        self.btn_jar.pack(side="left", padx=(8, 0))
        self.lbl_jar_status = tk.Label(
            jar_body, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 9), anchor="w", justify="left", wraplength=680
        )
        self.lbl_jar_status.pack(fill="x", pady=(6, 0))

        # Card 2: Targets & Output
        self.hdr_tgt, tgt_body = self._make_card(self.root)
        crow = tk.Frame(tgt_body, bg=self.CARD)
        crow.pack(fill="x", pady=(0, 8))
        self.chk_win = tk.Checkbutton(
            crow,
            variable=self.win_var,
            command=self._refresh_build_btn,
            bg=self.CARD,
            fg=self.FG,
            selectcolor=self.INPUT_BG,
            activebackground=self.CARD,
            activeforeground=self.FG,
            font=("Segoe UI", 10, "bold"),
        )
        self.chk_win.pack(side="left", padx=(0, 26))
        self.chk_and = tk.Checkbutton(
            crow,
            variable=self.and_var,
            command=self._refresh_build_btn,
            bg=self.CARD,
            fg=self.FG,
            selectcolor=self.INPUT_BG,
            activebackground=self.CARD,
            activeforeground=self.FG,
            font=("Segoe UI", 10, "bold"),
        )
        self.chk_and.pack(side="left")

        orow = tk.Frame(tgt_body, bg=self.CARD)
        orow.pack(fill="x")
        self.lbl_out = tk.Label(orow, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 9), width=8, anchor="w")
        self.lbl_out.pack(side="left")
        self.ent_out = self._make_entry(orow, self.out_var)
        self.ent_out.pack(side="left", fill="x", expand=True, ipady=4)
        self.btn_out = self._make_btn(orow, "", self._browse_out)
        self.btn_out.pack(side="left", padx=(8, 0))

        # Card 3: Build & log
        self.hdr_build, build_body = self._make_card(self.root)
        brow = tk.Frame(build_body, bg=self.CARD)
        brow.pack(fill="x", pady=(0, 10))
        self.btn_build = self._make_btn(brow, "", self._start_build, primary=True)
        self.btn_build.pack(side="left")
        self.btn_open = self._make_btn(brow, "", self._open_out)
        self.btn_open.pack(side="left", padx=(10, 0))
        self.lbl_stage = tk.Label(brow, textvariable=self.stage_var, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 9))
        self.lbl_stage.pack(side="right")

        self.progress = self.ttk.Progressbar(
            build_body, mode="determinate", maximum=100, style="Orange.Horizontal.TProgressbar"
        )
        self.progress.pack(fill="x", pady=(0, 8))

        lframe = tk.Frame(build_body, bg=self.INPUT_BG)
        lframe.pack(fill="both", expand=True)
        self.log_text = tk.Text(
            lframe,
            height=9,
            bg=self.INPUT_BG,
            fg="#DCDDE4",
            font=("Consolas", 8),
            relief="flat",
            wrap="word",
            state="disabled",
        )
        sb = tk.Scrollbar(lframe, command=self.log_text.yview)
        self.log_text.configure(yscrollcommand=sb.set)
        sb.pack(side="right", fill="y")
        self.log_text.pack(side="left", fill="both", expand=True, padx=4, pady=4)
        build_body.master.pack_configure(fill="both", expand=True)

    def _apply_lang(self) -> None:
        self.root.title(self._tr("title"))
        self.lbl_title.config(text=self._tr("header_title"))
        self.lbl_sub.config(text=self._tr("header_sub"))
        self.btn_lang.config(text=self._tr("lang_btn"))
        self.hdr_jar.config(text=self._tr("sec_jar"))
        self.btn_jar.config(text=self._tr("browse"))
        self.hdr_tgt.config(text=self._tr("sec_targets"))
        self.chk_win.config(text=self._tr("chk_win"))
        self.chk_and.config(text=self._tr("chk_and"))
        self.lbl_out.config(text=self._tr("out_label"))
        self.btn_out.config(text=self._tr("browse"))
        self.hdr_build.config(text=self._tr("sec_build"))
        self.btn_build.config(text=self._tr("btn_building") if self.building else self._tr("btn_build"))
        self.btn_open.config(text=self._tr("btn_open"))
        if not self.building and self.progress["value"] == 0:
            self.stage_var.set(self._tr("stage_idle"))
        self._render_jar_status()
        self._refresh_build_btn()

    def _toggle_lang(self) -> None:
        self.lang = "en" if self.lang == "ru" else "ru"
        self._apply_lang()

    def _autodetect_jar(self) -> None:
        search_dirs = [DEFAULT_OUT_BASE]
        if not getattr(sys, "frozen", False):
            search_dirs.append(BUNDLE_DIR.parent)
        for base in search_dirs:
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
        self._refresh_build_btn()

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

    def _refresh_build_btn(self) -> None:
        has_target = bool(self.win_var.get()) or bool(self.and_var.get())
        can_build = (not self.building) and self.jar_valid and has_target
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

        path = filedialog.askdirectory(title=self._tr("dlg_dir"))
        if path:
            self.out_var.set(path)

    def _open_out(self) -> None:
        target = Path(self.out_var.get().strip() or (DEFAULT_OUT_BASE / "PlaymanExtremeRunningRemake"))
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
        self.progress["value"] = 0
        self.log_text.config(state="normal")
        self.log_text.delete("1.0", "end")
        self.log_text.config(state="disabled")
        self.btn_build.config(text=self._tr("btn_building"), state="disabled")

        jar_path = Path(self.jar_var.get().strip())
        out_dir = Path(self.out_var.get().strip() or (DEFAULT_OUT_BASE / "PlaymanExtremeRunningRemake"))

        def worker() -> None:
            from tkinter import messagebox

            try:
                res = run_standalone_build(
                    jar_path=jar_path,
                    targets=targets,
                    out_dir=out_dir,
                    shells_dir=SHELLS_DIR,
                    log_cb=lambda m: self.root.after(0, self._append_log, m),
                    progress_cb=lambda p, s: self.root.after(0, self._on_progress, p, s),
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
# Entrypoint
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
    # Ensure UTF-8 stdout/stderr when redirected on Windows (avoid cp1251 errors on '×' etc.)
    for stream_name in ("stdout", "stderr"):
        st = getattr(sys, stream_name, None)
        if st is not None and hasattr(st, "reconfigure"):
            try:
                st.reconfigure(encoding="utf-8", errors="replace")
            except Exception:
                pass

    parser = argparse.ArgumentParser(description="Playman Extreme Running Remake Standalone Installer")
    parser.add_argument("--cli", action="store_true", help="Run headless CLI mode")
    parser.add_argument("--jar", type=Path, default=None, help="Path to 240x320 non-Nokia Playman JAR")
    parser.add_argument("--targets", type=str, default="both", help="windows, android, both, or windows,android")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT_BASE / "PlaymanExtremeRunningRemake")
    parser.add_argument("--shells", type=Path, default=SHELLS_DIR)
    parser.add_argument("--validate-only", action="store_true", help="Validate --jar and print JSON")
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
            print("ERROR: --cli requires --jar <path>", file=sys.stderr)
            return 2
        try:
            run_standalone_build(
                jar_path=args.jar,
                targets=_parse_targets(args.targets),
                out_dir=args.out,
                shells_dir=args.shells,
                log_cb=print,
                progress_cb=lambda pct, msg: print(f"--- [{pct:3d}%] {msg} ---"),
            )
            return 0
        except Exception as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            return 1

    import tkinter as tk

    root = tk.Tk()
    app = StandaloneInstallerApp(root)
    if args.jar:
        app._set_jar_path(str(args.jar))
    root.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
