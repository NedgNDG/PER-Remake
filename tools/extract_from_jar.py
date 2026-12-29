#!/usr/bin/env python3
"""
BYOJ (Bring Your Own JAR) extractor & validator for Playman Extreme Running Remake (Godot 4.8).

Reads ANY localization of the non-Nokia 240x320 Playman Extreme Running JAR (v1.0.4) and exports:
  - icon.png
  - sprites/atlas_g0.png .. atlas_g8.png (RGBA, 1px transparent padding)
  - sprites/sprites_manifest.json (1080 slots + 314 sprite_id transform maps)
  - sprites/_qa_highlights.png (visual QA strip: flags, faces, graffiti, goal)
  - meta/game_tables.json (i, b0, b1 tables including I_a1_i 169x14 moves)
  - scenes_k/k00.json .. k13.json (scene/background/entity short arrays)
  - levels/districts.json + district_00.json .. district_11.json (RLE unpacked)
  - audio/track_00.ogg .. track_16.ogg (rendered from JAR 's' MIDI via JDK + FFmpeg, or --reuse-audio)

Uses pure Python 3 stdlib (no Pillow required).
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple


# Expected structural signature of the non-Nokia 240x320 edition (localization-independent)
EXPECTED_I_LEN = 1903
EXPECTED_B0_LEN = 9857
EXPECTED_B1_LEN = 12326
EXPECTED_B2_LEN = 18250
EXPECTED_PALETTE_COUNT = 113
EXPECTED_MIDI_TRACKS = 17
EXPECTED_PACK_SLOTS = [0, 900, 902, 928, 967, 969, 972, 975, 978, 1080]
REQUIRED_JAR_ENTRIES = (
    ["i", "p", "b0", "b1", "b2", "s", "i.png"]
    + [f"g{idx}" for idx in range(9)]
    + [f"k{idx}" for idx in range(14)]
)
REQUIRED_KEY_SPRITE_IDS = list(range(66, 80)) + [159]


# ---------------------------------------------------------------------------
# Pure-Python RGBA PNG writer
# ---------------------------------------------------------------------------

def _png_chunk(tag: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(tag + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)


def write_png_rgba(path: Path, width: int, height: int, rgba: bytes) -> None:
    if width <= 0 or height <= 0:
        raise ValueError(f"Invalid PNG dimensions: {width}x{height}")
    expected = width * height * 4
    if len(rgba) != expected:
        raise ValueError(f"RGBA buffer size mismatch: got {len(rgba)}, expected {expected}")

    stride = width * 4
    raw_rows = bytearray((stride + 1) * height)
    for y in range(height):
        dst_off = y * (stride + 1)
        src_off = y * stride
        raw_rows[dst_off] = 0  # filter type None
        raw_rows[dst_off + 1 : dst_off + 1 + stride] = rgba[src_off : src_off + stride]

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw_rows), level=6)
    png = b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", ihdr) + _png_chunk(b"IDAT", idat) + _png_chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


# ---------------------------------------------------------------------------
# Binary reader helper
# ---------------------------------------------------------------------------

class Reader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.pos = 0

    def remaining(self) -> int:
        return len(self.data) - self.pos

    def read_u8(self) -> int:
        val = self.data[self.pos]
        self.pos += 1
        return val

    def read_i8(self) -> int:
        (val,) = struct.unpack_from(">b", self.data, self.pos)
        self.pos += 1
        return val

    def read_u16(self) -> int:
        (val,) = struct.unpack_from(">H", self.data, self.pos)
        self.pos += 2
        return val

    def read_i16(self) -> int:
        (val,) = struct.unpack_from(">h", self.data, self.pos)
        self.pos += 2
        return val

    def read_bytes(self, n: int) -> bytes:
        out = self.data[self.pos : self.pos + n]
        if len(out) != n:
            raise EOFError(f"Expected {n} bytes at {self.pos}, got {len(out)}")
        self.pos += n
        return out


# ---------------------------------------------------------------------------
# Palettes & sprite decoding (matches SpriteDecoder.java byte-for-byte)
# ---------------------------------------------------------------------------

def parse_palettes(data: bytes) -> List[List[Tuple[int, int, int, int]]]:
    r = Reader(data)
    count = r.read_u8()
    palettes: List[List[Tuple[int, int, int, int]]] = []
    for _ in range(count):
        colors = r.read_u8()
        pal: List[Tuple[int, int, int, int]] = [(0, 0, 0, 0)]  # index 0 is transparent
        for _c in range(1, colors):
            rgb565 = r.read_u16()
            cr = ((rgb565 >> 11) & 0x1F) * 255 // 31
            cg = ((rgb565 >> 5) & 0x3F) * 255 // 63
            cb = (rgb565 & 0x1F) * 255 // 31
            pal.append((cr, cg, cb, 255))
        palettes.append(pal)
    return palettes


def decode_rgba(pixels: bytes, w: int, h: int, pal: int, palettes: List[List[Tuple[int, int, int, int]]]) -> bytes:
    count = w * h
    out = bytearray(count * 4)
    if pal == 255:
        # Original v240 32-bit sprites store pixels in BGRA order -> convert to RGBA
        for i in range(count):
            p = i * 4
            b = pixels[p]
            g = pixels[p + 1]
            r = pixels[p + 2]
            a = pixels[p + 3]
            out[p] = r
            out[p + 1] = g
            out[p + 2] = b
            out[p + 3] = a
    else:
        table = palettes[pal]
        tlen = len(table)
        for i in range(count):
            idx = pixels[i]
            if idx < tlen:
                r, g, b, a = table[idx]
            else:
                r = g = b = a = 0
            p = i * 4
            out[p] = r
            out[p + 1] = g
            out[p + 2] = b
            out[p + 3] = a
    return bytes(out)


def transform_rgba(src: bytes, w: int, h: int, code: int) -> Tuple[bytes, int, int]:
    """Matches SpriteDecoder.transformArgb exactly."""
    swaps = code in (1, 3, 6, 7)
    tw, th = (h, w) if swaps else (w, h)
    dst = bytearray(w * h * 4)
    if code == 1:  # rotate 90 CW -> (h-1-y, x)
        for y in range(h):
            ny = h - 1 - y
            for x in range(w):
                si = (y * w + x) * 4
                di = (x * h + ny) * 4
                dst[di : di + 4] = src[si : si + 4]
    elif code == 2:  # rotate 180 -> (w-1-x, h-1-y)
        for y in range(h):
            ny = h - 1 - y
            for x in range(w):
                si = (y * w + x) * 4
                di = (ny * w + (w - 1 - x)) * 4
                dst[di : di + 4] = src[si : si + 4]
    elif code == 3:  # rotate 270 CW -> (y, w-1-x)
        for y in range(h):
            for x in range(w):
                si = (y * w + x) * 4
                di = ((w - 1 - x) * h + y) * 4
                dst[di : di + 4] = src[si : si + 4]
    elif code == 4:  # flip H -> (w-1-x, y)
        for y in range(h):
            for x in range(w):
                si = (y * w + x) * 4
                di = (y * w + (w - 1 - x)) * 4
                dst[di : di + 4] = src[si : si + 4]
    elif code == 5:  # flip V -> (x, h-1-y)
        for y in range(h):
            ny = h - 1 - y
            for x in range(w):
                si = (y * w + x) * 4
                di = (ny * w + x) * 4
                dst[di : di + 4] = src[si : si + 4]
    elif code == 6:  # transpose -> (y, x)
        for y in range(h):
            for x in range(w):
                si = (y * w + x) * 4
                di = (x * h + y) * 4
                dst[di : di + 4] = src[si : si + 4]
    elif code == 7:  # anti-transpose -> (h-1-y, w-1-x)
        for y in range(h):
            ny = h - 1 - y
            for x in range(w):
                si = (y * w + x) * 4
                di = ((w - 1 - x) * h + ny) * 4
                dst[di : di + 4] = src[si : si + 4]
    else:
        return src, w, h
    return bytes(dst), tw, th


def pack_shelf_atlas(
    items: List[Tuple[int, int, int, bytes]],
    max_width: int = 1024,
    padding: int = 1,
) -> Tuple[int, int, bytes, Dict[int, Tuple[int, int, int, int]]]:
    """Pack (slot, w, h, rgba) items into a shelf-packed RGBA atlas."""
    if not items:
        return 1, 1, b"\x00\x00\x00\x00", {}

    # Sort tallest first for compact packing while keeping deterministic order
    sorted_items = sorted(items, key=lambda it: (-it[2], -it[1], it[0]))
    atlas_w = min(max_width, max(max(it[1] + padding * 2 for it in sorted_items), 64))
    # Round up width to power of two if small, capped at max_width
    if atlas_w < max_width:
        p = 64
        while p < atlas_w and p < max_width:
            p *= 2
        atlas_w = min(p, max_width)

    placements: Dict[int, Tuple[int, int, int, int]] = {}
    cur_x = padding
    cur_y = padding
    row_h = 0

    for slot, w, h, _rgba in sorted_items:
        if cur_x + w + padding > atlas_w:
            cur_x = padding
            cur_y += row_h + padding
            row_h = 0
        placements[slot] = (cur_x, cur_y, w, h)
        cur_x += w + padding
        if h > row_h:
            row_h = h

    atlas_h = cur_y + row_h + padding
    buf = bytearray(atlas_w * atlas_h * 4)

    for slot, w, h, rgba in sorted_items:
        px, py, _pw, _ph = placements[slot]
        row_bytes = w * 4
        for y in range(h):
            dst_off = ((py + y) * atlas_w + px) * 4
            src_off = y * row_bytes
            buf[dst_off : dst_off + row_bytes] = rgba[src_off : src_off + row_bytes]

    return atlas_w, atlas_h, bytes(buf), placements


def blit_rgba(
    dst: bytearray,
    dst_w: int,
    dst_h: int,
    src: bytes,
    src_w: int,
    src_h: int,
    ox: int,
    oy: int,
    scale: int = 1,
) -> None:
    for y in range(src_h):
        for x in range(src_w):
            si = (y * src_w + x) * 4
            sr, sg, sb, sa = src[si], src[si + 1], src[si + 2], src[si + 3]
            if sa == 0:
                continue
            for sy in range(scale):
                dy = oy + y * scale + sy
                if dy < 0 or dy >= dst_h:
                    continue
                for sx in range(scale):
                    dx = ox + x * scale + sx
                    if dx < 0 or dx >= dst_w:
                        continue
                    di = (dy * dst_w + dx) * 4
                    if sa == 255:
                        dst[di] = sr
                        dst[di + 1] = sg
                        dst[di + 2] = sb
                        dst[di + 3] = 255
                    else:
                        inv = 255 - sa
                        dst[di] = (sr * sa + dst[di] * inv) // 255
                        dst[di + 1] = (sg * sa + dst[di + 1] * inv) // 255
                        dst[di + 2] = (sb * sa + dst[di + 2] * inv) // 255
                        dst[di + 3] = min(255, sa + dst[di + 3] * inv // 255)


def build_qa_sheet(
    out_path: Path,
    slot_images: Dict[int, Tuple[int, int, bytes]],
    sprite_variants: Dict[str, Dict[str, int]],
) -> None:
    """Create a 3x-zoomed visual QA strip of key sprites (flags, faces, graffiti, goal)."""
    groups = [
        ("Flags 137..140, Goal 191", [137, 138, 139, 140, 191]),
        ("Faces 76..79 (v240)", [76, 77, 78, 79]),
        ("Graffiti 66..75 (v240)", list(range(66, 76))),
        ("UI/FX 141..156", list(range(141, 157))),
    ]
    scale = 3
    pad = 8
    max_row_w = 0
    rows_data = []
    for _label, ids in groups:
        row_items = []
        rx = pad
        rh = 0
        for sid in ids:
            var = sprite_variants.get(str(sid))
            if not var:
                continue
            slot = var.get("0")
            if slot is None or slot not in slot_images:
                continue
            w, h, rgba = slot_images[slot]
            row_items.append((sid, rx, w, h, rgba))
            rx += w * scale + pad
            rh = max(rh, h * scale)
        max_row_w = max(max_row_w, rx)
        rows_data.append((rh, row_items))

    sheet_w = max(max_row_w, 320)
    sheet_h = pad + sum(rh + pad for rh, _ in rows_data)
    canvas = bytearray(sheet_w * sheet_h * 4)
    # Dark checkerboard background so transparency & white outlines are clearly visible
    for y in range(sheet_h):
        for x in range(sheet_w):
            c = 44 if ((x // 12 + y // 12) % 2 == 0) else 58
            i = (y * sheet_w + x) * 4
            canvas[i] = c
            canvas[i + 1] = c + 2
            canvas[i + 2] = c + 8
            canvas[i + 3] = 255

    cy = pad
    for rh, row_items in rows_data:
        for _sid, rx, w, h, rgba in row_items:
            blit_rgba(canvas, sheet_w, sheet_h, rgba, w, h, rx, cy + (rh - h * scale) // 2, scale=scale)
        cy += rh + pad

    write_png_rgba(out_path, sheet_w, sheet_h, bytes(canvas))


# ---------------------------------------------------------------------------
# Binary table unpack helpers
# ---------------------------------------------------------------------------

def unpack_shorts(buf: bytes, offset: int, byte_len: int) -> List[int]:
    if byte_len % 2 != 0:
        raise ValueError(f"Short chunk byte_len {byte_len} not divisible by 2")
    n = byte_len // 2
    return list(struct.unpack_from(f">{n}h", buf, offset))


def unpack_ints(buf: bytes, offset: int, byte_len: int) -> List[int]:
    if byte_len % 4 != 0:
        raise ValueError(f"Int chunk byte_len {byte_len} not divisible by 4")
    n = byte_len // 4
    return list(struct.unpack_from(f">{n}i", buf, offset))


def unpack_district_map(shorts: List[int], mission_modes: List[int]) -> Tuple[int, int, List[int], List[dict]]:
    """Matches GameEngine.n(district, mode) RLE decoder and 6-slot mode table (modes 0..5)."""
    width = shorts[0]
    height = shorts[1]
    total = width * height
    tiles: List[int] = []
    idx = 2
    while len(tiles) < total:
        count = shorts[idx] + 1
        val = shorts[idx + 1]
        idx += 2
        tiles.extend([val] * count)
    if len(tiles) != total:
        raise ValueError(f"RLE overflow: decoded {len(tiles)} tiles, expected {total}")

    mode_slots: Dict[int, Optional[dict]] = {}
    cursor = idx
    slot_idx = 0
    while cursor < len(shorts):
        if shorts[cursor] == -1:
            mode_slots[slot_idx] = None
            cursor += 1
            slot_idx += 1
            continue

        start_x = shorts[cursor]
        start_y = shorts[cursor + 1]
        cursor += 2

        goal: Optional[List[int]] = None
        if shorts[cursor] != -2:
            goal = [shorts[cursor], shorts[cursor + 1]]
            cursor += 2
        else:
            cursor += 1

        bot_start: Optional[List[int]] = None
        if shorts[cursor] != -2:
            bot_start = [shorts[cursor], shorts[cursor + 1]]
            cursor += 2
        else:
            cursor += 1

        flags: List[List[int]] = []
        while shorts[cursor] != -1:
            fx = shorts[cursor]
            fy = shorts[cursor + 1]
            flags.append([fx, fy])
            cursor += 2
        cursor += 1  # consume -1 slot terminator

        mode_slots[slot_idx] = {
            "mode": slot_idx,
            "start": [start_x, start_y],
            "goal": goal,
            "bot_start": bot_start,
            "flags": flags,
        }
        slot_idx += 1

    if cursor != len(shorts):
        raise ValueError(f"District chunk alignment mismatch: cursor={cursor}, len={len(shorts)}")

    if slot_idx != 6:
        raise ValueError(f"Expected 6 mode slots, got {slot_idx}")

    missions: List[dict] = []
    for m_idx, mode_id in enumerate(mission_modes):
        slot_data = mode_slots.get(mode_id)
        if slot_data is None:
            raise ValueError(f"Mission {m_idx} references empty mode slot {mode_id}")
        missions.append({
            "index": m_idx,
            "mode": mode_id,
            "start": slot_data["start"],
            "goal": slot_data["goal"],
            "bot_start": slot_data["bot_start"],
            "flags": slot_data["flags"],
        })

    return width, height, tiles, missions


# ---------------------------------------------------------------------------
# JAR validation (240x320 non-Nokia, any localization)
# ---------------------------------------------------------------------------

def _fail(error_ru: str, error_en: str, info: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    return {
        "ok": False,
        "error_ru": error_ru,
        "error_en": error_en,
        "info": info or {},
    }


def _parse_manifest_headers(raw: bytes) -> Dict[str, str]:
    text = raw.decode("utf-8", errors="replace")
    headers: Dict[str, str] = {}
    last_key: Optional[str] = None
    for line in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        if not line.strip():
            continue
        if line.startswith(" ") and last_key is not None:
            headers[last_key] += line[1:]
        elif ":" in line:
            k, v = line.split(":", 1)
            last_key = k.strip().lower()
            headers[last_key] = v.strip()
    return headers


def validate_jar(jar_path: Path) -> Dict[str, Any]:
    """Validate that jar_path is a non-Nokia 240x320 Playman Extreme Running JAR (any localization)."""
    info: Dict[str, Any] = {}
    if not jar_path.is_file():
        return _fail(
            f"Файл не найден: {jar_path}",
            f"File not found: {jar_path}",
            info,
        )

    if not zipfile.is_zipfile(jar_path):
        return _fail(
            "Выбранный файл не является корректным JAR/ZIP-архивом.",
            "Selected file is not a valid JAR/ZIP archive.",
            info,
        )

    try:
        with zipfile.ZipFile(jar_path, "r") as zf:
            names = set(zf.namelist())

            # Check 2: Manifest & explicit Nokia edition rejection
            # Note: do NOT inspect d.class for com/nokia/ imports because the standard
            # Sony Ericsson / MIDP-2.0 240x320 JAR also references com.nokia.mid.ui.DeviceControl.
            manifest_headers: Dict[str, str] = {}
            if "META-INF/MANIFEST.MF" in names:
                try:
                    manifest_headers = _parse_manifest_headers(zf.read("META-INF/MANIFEST.MF"))
                except Exception:
                    manifest_headers = {}

            midlet_name = manifest_headers.get("midlet-name", "")
            midlet_version = manifest_headers.get("midlet-version", "")
            if midlet_name:
                info["midlet_name"] = midlet_name
            if midlet_version:
                info["midlet_version"] = midlet_version

            nokia_header_prefixes = (
                "nokia-midlet-",
                "nokia-scalable-icon",
                "nokia-ui-",
                "nokia-platform",
            )
            for hk in manifest_headers:
                if hk.startswith(nokia_header_prefixes):
                    return _fail(
                        f"Обнаружена версия для Nokia (заголовок манифеста «{hk}»). "
                        "Нужна версия 240×320 не для Nokia.",
                        f"Nokia edition detected (manifest header '{hk}'). "
                        "A non-Nokia 240×320 JAR is required.",
                        info,
                    )

            for field in ("midlet-name", "midlet-description", "midlet-vendor", "created-by"):
                val = manifest_headers.get(field, "")
                if "nokia" in val.lower():
                    return _fail(
                        f"Обнаружена версия для Nokia ({field}: «{val}»). "
                        "Нужна версия 240×320 не для Nokia.",
                        f"Nokia edition detected ({field}: '{val}'). "
                        "A non-Nokia 240×320 JAR is required.",
                        info,
                    )

            # Check 3: Required resource files (localization file 'l' is NOT validated)
            missing = [entry for entry in REQUIRED_JAR_ENTRIES if entry not in names]
            if missing:
                missing_str = ", ".join(missing[:8])
                if len(missing) > 8:
                    missing_str += f" (+{len(missing) - 8})"
                return _fail(
                    f"В JAR отсутствуют обязательные ресурсы Playman Extreme Running: {missing_str}.",
                    f"Missing required Playman Extreme Running entries in JAR: {missing_str}.",
                    info,
                )

            if "l" in names:
                info["locale_file_bytes"] = zf.getinfo("l").file_size

            # Check 4: Exact 240x320 non-Nokia binary structure
            i_data = zf.read("i")
            if len(i_data) == 1916:
                return _fail(
                    "Обнаружена версия 480×800 (X1i). Требуется версия 240×320 (не для Nokia).",
                    "Detected 480×800 (X1i) edition. A non-Nokia 240×320 JAR is required.",
                    info,
                )
            if len(i_data) != EXPECTED_I_LEN:
                return _fail(
                    f"Несовместимая версия игры (размер таблицы 'i': {len(i_data)} байт, ожидается {EXPECTED_I_LEN}). "
                    "Вероятно, это другое разрешение или сборка для Nokia.",
                    f"Incompatible game edition (table 'i' size: {len(i_data)} bytes, expected {EXPECTED_I_LEN}). "
                    "Likely another resolution or a Nokia build.",
                    info,
                )

            a_s = list(struct.unpack_from(">593h", i_data, 17))
            d_i = list(struct.unpack_from(">175i", i_data, 17 + 593 * 2))
            pack_slots = a_s[35:45]
            if pack_slots != EXPECTED_PACK_SLOTS:
                return _fail(
                    f"Несовместимая таблица спрайтов (pack_slots={pack_slots}). "
                    "Требуется стандартная версия 240×320 (не для Nokia).",
                    f"Incompatible sprite table (pack_slots={pack_slots}). "
                    "A standard non-Nokia 240×320 JAR is required.",
                    info,
                )

            for bname, expected_len in (("b0", EXPECTED_B0_LEN), ("b1", EXPECTED_B1_LEN), ("b2", EXPECTED_B2_LEN)):
                actual_len = len(zf.read(bname))
                if actual_len != expected_len:
                    return _fail(
                        f"Несовместимый размер таблицы '{bname}': {actual_len} байт (ожидается {expected_len}).",
                        f"Incompatible '{bname}' table size: {actual_len} bytes (expected {expected_len}).",
                        info,
                    )

            try:
                palettes = parse_palettes(zf.read("p"))
            except Exception as exc:
                return _fail(
                    f"Не удалось прочитать палитры 'p': {exc}",
                    f"Failed to parse palettes 'p': {exc}",
                    info,
                )
            if len(palettes) != EXPECTED_PALETTE_COUNT:
                return _fail(
                    f"Несовместимое количество палитр: {len(palettes)} (ожидается {EXPECTED_PALETTE_COUNT}). "
                    "Вероятно, другое разрешение или сборка для Nokia.",
                    f"Incompatible palette count: {len(palettes)} (expected {EXPECTED_PALETTE_COUNT}). "
                    "Likely another resolution or a Nokia build.",
                    info,
                )

            # Verify 17 MIDI tracks at exact offsets d_i[4:21] inside 's'
            s_data = zf.read("s")
            offsets = list(d_i[4:21]) + [len(s_data)]
            prev_off = -1
            for idx in range(EXPECTED_MIDI_TRACKS):
                st = offsets[idx]
                en = offsets[idx + 1]
                if st < 0 or st <= prev_off or en <= st or en > len(s_data):
                    mthd_count = s_data.count(b"MThd")
                    return _fail(
                        f"Несовместимый аудиоархив 's' (найдено MIDI-заголовков: {mthd_count}, "
                        f"ожидается {EXPECTED_MIDI_TRACKS}). Вероятно, урезанная/Nokia/480×800 версия.",
                        f"Incompatible audio archive 's' (found {mthd_count} MIDI headers, "
                        f"expected {EXPECTED_MIDI_TRACKS}). Likely a cut/Nokia/480×800 build.",
                        info,
                    )
                if s_data[st : st + 4] != b"MThd":
                    mthd_count = s_data.count(b"MThd")
                    return _fail(
                        f"Трек #{idx} в архиве 's' не является MIDI (найдено MIDI: {mthd_count}). "
                        "Версии с AMR/WAV или урезанным звуком не поддерживаются.",
                        f"Track #{idx} in archive 's' is not MIDI (found {mthd_count} MIDI headers). "
                        "AMR/WAV or cut-audio editions are not supported.",
                        info,
                    )
                prev_off = st

            # Dry-validate g0..g8 sprite packs (exact 1080 slots, no unconsumed bytes)
            total_slots = 0
            for pack_idx in range(9):
                start_slot = pack_slots[pack_idx]
                end_slot = pack_slots[pack_idx + 1]
                r = Reader(zf.read(f"g{pack_idx}"))
                slot = start_slot
                while slot < end_slot:
                    w = r.read_u16()
                    h = r.read_u16()
                    pal = r.read_u8()
                    is_rgba = pal == 255
                    if not is_rgba and pal >= len(palettes):
                        return _fail(
                            f"Спрайт {slot} в g{pack_idx} ссылается на несуществующую палитру {pal}.",
                            f"Sprite {slot} in g{pack_idx} references invalid palette {pal}.",
                            info,
                        )
                    byte_len = (w * 4 if is_rgba else w) * h
                    r.read_bytes(byte_len)
                    extra_count = r.read_u8() & 0x0F
                    if extra_count > 0:
                        r.read_bytes(extra_count)
                        slot += extra_count
                    slot += 1
                    total_slots += 1 + extra_count
                if slot != end_slot or r.remaining() != 0:
                    return _fail(
                        f"Повреждён или несовместим пакет спрайтов g{pack_idx} "
                        f"(slot={slot}/{end_slot}, остаток={r.remaining()} байт).",
                        f"Corrupt or incompatible sprite pack g{pack_idx} "
                        f"(slot={slot}/{end_slot}, remaining={r.remaining()} bytes).",
                        info,
                    )

            # Verify key sprite IDs exist within valid slot bounds
            slot_count = pack_slots[-1]
            for sid in REQUIRED_KEY_SPRITE_IDS:
                base_slot = a_s[45 + sid]
                if base_slot < 0 or base_slot >= slot_count:
                    return _fail(
                        f"Отсутствует ключевой спрайт ID {sid} (slot={base_slot}).",
                        f"Key sprite ID {sid} is missing or out of bounds (slot={base_slot}).",
                        info,
                    )

            # Verify k0..k13 scene arrays
            for k_idx in range(14):
                k_len = len(zf.read(f"k{k_idx}"))
                if k_len <= 0 or (k_len % 2) != 0:
                    return _fail(
                        f"Повреждён файл сцены k{k_idx} (размер {k_len} байт).",
                        f"Corrupt scene file k{k_idx} (size {k_len} bytes).",
                        info,
                    )

    except zipfile.BadZipFile:
        return _fail(
            "JAR-архив повреждён (BadZipFile).",
            "JAR archive is corrupted (BadZipFile).",
            info,
        )
    except Exception as exc:
        return _fail(
            f"Ошибка проверки JAR: {exc}",
            f"JAR validation error: {exc}",
            info,
        )

    info.update(
        {
            "resolution": "240x320",
            "slot_count": pack_slots[-1],
            "palette_count": len(palettes),
            "midi_tracks": EXPECTED_MIDI_TRACKS,
            "districts": 12,
        }
    )
    return {
        "ok": True,
        "error_ru": "",
        "error_en": "",
        "info": info,
    }


# ---------------------------------------------------------------------------
# Audio extraction / reuse
# ---------------------------------------------------------------------------

def _find_jdk_bins(jdk_dir: Optional[Path] = None) -> Tuple[str, str]:
    """Locate javac and java executables, preferring JDK 21 on Windows."""
    exe_suffix = ".exe" if os.name == "nt" else ""
    candidates: List[Path] = []
    if jdk_dir is not None:
        candidates.append(jdk_dir)

    java_home = os.environ.get("JAVA_HOME")
    if java_home:
        jp = Path(java_home)
        if "21" in jp.name:
            candidates.insert(0, jp) if jdk_dir is None else candidates.append(jp)
        else:
            candidates.append(jp)

    if os.name == "nt":
        java_root = Path(r"C:\Program Files\Java")
        if java_root.is_dir():
            jdk21 = sorted(java_root.glob("jdk-21*"), reverse=True)
            other = sorted(
                [p for p in java_root.glob("jdk-*") if p not in jdk21],
                reverse=True,
            )
            candidates.extend(jdk21)
            candidates.extend(other)

    for c in candidates:
        jc = c / "bin" / f"javac{exe_suffix}"
        jv = c / "bin" / f"java{exe_suffix}"
        if jc.is_file() and jv.is_file():
            return str(jc), str(jv)

    jc_path = shutil.which("javac")
    jv_path = shutil.which("java")
    if jc_path and jv_path:
        return jc_path, jv_path

    raise FileNotFoundError(
        "JDK (javac + java) not found. Install JDK 21 or pass --jdk <path>."
    )


def _find_ffmpeg(ffmpeg_arg: Optional[Path] = None) -> str:
    """Locate FFmpeg executable."""
    if ffmpeg_arg is not None and ffmpeg_arg.is_file():
        return str(ffmpeg_arg)

    w = shutil.which("ffmpeg")
    if w:
        return w

    try:
        import imageio_ffmpeg  # type: ignore

        exe = imageio_ffmpeg.get_ffmpeg_exe()
        if exe and Path(exe).is_file():
            return exe
    except Exception:
        pass

    if os.name == "nt":
        for p in (
            Path(r"C:\ffmpeg\bin\ffmpeg.exe"),
            Path(r"C:\Program Files\ffmpeg\bin\ffmpeg.exe"),
            Path(r"C:\Program Files (x86)\ffmpeg\bin\ffmpeg.exe"),
        ):
            if p.is_file():
                return str(p)

    raise FileNotFoundError(
        "FFmpeg not found. Install ffmpeg, imageio-ffmpeg, or pass --ffmpeg <exe>."
    )


def copy_or_render_audio(
    zf: zipfile.ZipFile,
    d_i: List[int],
    audio_out: Path,
    reuse_audio: Optional[Path],
    render_audio: bool,
    project_root: Path,
    jdk_dir: Optional[Path] = None,
    ffmpeg_exe_arg: Optional[Path] = None,
) -> int:
    audio_out.mkdir(parents=True, exist_ok=True)
    if not render_audio and reuse_audio and reuse_audio.is_dir():
        existing = [reuse_audio / f"track_{i:02d}.ogg" for i in range(17)]
        if all(p.is_file() and p.stat().st_size > 1000 for p in existing):
            for p in existing:
                shutil.copy2(p, audio_out / p.name)
            print(f"[audio] Reused 17 OGG tracks from {reuse_audio}")
            return 17

    # Slice MIDI from 's' inside the JAR and render via tools/RenderMidiToWav.java + ffmpeg
    s_data = zf.read("s")
    offsets = list(d_i[4:21]) + [len(s_data)]
    renderer_java = project_root / "tools" / "RenderMidiToWav.java"
    if not renderer_java.is_file():
        raise FileNotFoundError(f"Cannot render audio: missing {renderer_java}")

    javac_exe, java_exe = _find_jdk_bins(jdk_dir)
    ffmpeg_exe = _find_ffmpeg(ffmpeg_exe_arg)
    print(f"[audio] Using JDK: {java_exe}")
    print(f"[audio] Using FFmpeg: {ffmpeg_exe}")

    add_exports = ["--add-exports", "java.desktop/com.sun.media.sound=ALL-UNNAMED"]

    with tempfile.TemporaryDirectory(prefix="playman_midi_") as tmpdir:
        tmp = Path(tmpdir)
        midi_dir = tmp / "midi"
        wav_dir = tmp / "wav"
        cls_dir = tmp / "cls"
        midi_dir.mkdir()
        wav_dir.mkdir()
        cls_dir.mkdir()

        for i in range(17):
            start = offsets[i]
            end = offsets[i + 1]
            (midi_dir / f"track_{i:02d}.mid").write_bytes(s_data[start:end])

        subprocess.run(
            [javac_exe, *add_exports, "-d", str(cls_dir), str(renderer_java)],
            check=True,
        )
        subprocess.run(
            [java_exe, *add_exports, "-cp", str(cls_dir), "RenderMidiToWav", str(midi_dir), str(wav_dir)],
            check=True,
        )
        for i in range(17):
            wav = wav_dir / f"track_{i:02d}.wav"
            ogg = audio_out / f"track_{i:02d}.ogg"
            subprocess.run(
                [ffmpeg_exe, "-y", "-i", str(wav), "-c:a", "libvorbis", "-q:a", "5", str(ogg)],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if not ogg.is_file() or ogg.stat().st_size <= 1000:
                raise RuntimeError(f"Encoded OGG track invalid or too small: {ogg}")

    print(f"[audio] Rendered 17 OGG tracks from JAR 's' to {audio_out}")
    return 17


# ---------------------------------------------------------------------------
# Main extraction pipeline
# ---------------------------------------------------------------------------

def main() -> int:
    project_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(
        description="Validate and extract Playman Extreme Running (240x320 non-Nokia) assets for Godot 4.8"
    )
    parser.add_argument("--jar", type=Path, required=True, help="Path to Playman Extreme Running 240x320 (non-Nokia) JAR")
    parser.add_argument("--out", type=Path, default=project_root / "assets" / "raw_extracted")
    parser.add_argument("--audio-out", type=Path, default=project_root / "assets" / "audio")
    parser.add_argument(
        "--reuse-audio",
        type=Path,
        default=None,
        help="Optional directory with pre-rendered track_00.ogg .. track_16.ogg",
    )
    parser.add_argument("--render-audio", action="store_true", help="Force rendering MIDI from JAR instead of reusing OGGs")
    parser.add_argument("--validate-only", action="store_true", help="Only validate the JAR and print JSON result")
    parser.add_argument("--clean", action="store_true", help="Clean existing output directories before extracting")
    parser.add_argument("--jdk", type=Path, default=None, help="Path to JDK installation (containing bin/javac & bin/java)")
    parser.add_argument("--ffmpeg", type=Path, default=None, help="Path to ffmpeg executable")
    args = parser.parse_args()

    validation = validate_jar(args.jar)
    if args.validate_only:
        print(json.dumps(validation, ensure_ascii=False, indent=2))
        return 0 if validation["ok"] else 2

    if not validation["ok"]:
        print(f"ERROR: {validation['error_en']}", file=sys.stderr)
        print(f"ОШИБКА: {validation['error_ru']}", file=sys.stderr)
        return 2

    info = validation["info"]
    print(
        f"[validate] OK: {info.get('resolution')} | slots={info.get('slot_count')} | "
        f"palettes={info.get('palette_count')} | midi={info.get('midi_tracks')} | "
        f"name={info.get('midlet_name', 'unknown')}"
    )

    out_dir: Path = args.out
    audio_out: Path = args.audio_out
    if args.clean:
        if out_dir.exists():
            shutil.rmtree(out_dir)
        if audio_out.exists() and (args.render_audio or not args.reuse_audio):
            shutil.rmtree(audio_out)

    sprites_dir = out_dir / "sprites"
    meta_dir = out_dir / "meta"
    scenes_dir = out_dir / "scenes_k"
    levels_dir = out_dir / "levels"
    for d in (sprites_dir, meta_dir, scenes_dir, levels_dir):
        d.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(args.jar, "r") as zf:
        # 1. Extract app icon
        (out_dir / "icon.png").write_bytes(zf.read("i.png"))

        # 2. Parse metadata file 'i'
        i_data = zf.read("i")
        if len(i_data) != 1903:
            raise ValueError(f"Unexpected 'i' size: {len(i_data)} (expected 1903)")
        audio_flags = list(i_data[:17])
        a_s = list(struct.unpack_from(">593h", i_data, 17))
        d_i = list(struct.unpack_from(">175i", i_data, 17 + 593 * 2))
        pack_slots = a_s[35:45]  # 10 ints defining ranges for g0..g8
        print(f"[i] Loaded: 17 audio flags, 593 shorts, 175 ints, pack_slots={pack_slots}")

        # 3. Parse palettes 'p' and sprite packs 'g0..g8'
        palettes = parse_palettes(zf.read("p"))
        print(f"[p] Loaded {len(palettes)} RGB565 palettes")

        slot_count = pack_slots[-1]
        slots_meta: Dict[str, dict] = {}
        transform_codes = [0] * slot_count
        slot_images: Dict[int, Tuple[int, int, bytes]] = {}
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
                slot_images[slot] = (w, h, base_rgba)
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
                        slot_images[next_slot] = (tw, th, tr_rgba)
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

            if r.remaining() != 0:
                raise ValueError(f"g{pack_idx} has {r.remaining()} unconsumed bytes")

            atlas_w, atlas_h, atlas_rgba, placements = pack_shelf_atlas(pack_items, max_width=1024, padding=1)
            atlas_file = f"atlas_g{pack_idx}.png"
            write_png_rgba(sprites_dir / atlas_file, atlas_w, atlas_h, atlas_rgba)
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

            print(f"[g{pack_idx}] {pack_base:3d} base / {len(pack_items):3d} slots -> {atlas_file} ({atlas_w}x{atlas_h})")

        # Record next_transform_code for every slot
        for s_idx in range(slot_count):
            slots_meta[str(s_idx)]["next_transform_code"] = transform_codes[s_idx]

        # Build sprite_id -> variants map matching GameEngine.a_ri(sprite_id, transform)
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
            "source_jar": args.jar.name,
            "slot_count": slot_count,
            "base_count": total_base,
            "rgba_base_count": total_rgba_base,
            "sprite_id_count": len(sprite_id_to_variants),
            "pack_slots": pack_slots,
            "atlases": atlases_meta,
            "slots": slots_meta,
            "sprite_id_to_variants": sprite_id_to_variants,
        }
        (sprites_dir / "sprites_manifest.json").write_text(
            json.dumps(manifest, ensure_ascii=False, separators=(",", ":")), encoding="utf-8"
        )
        build_qa_sheet(sprites_dir / "_qa_highlights.png", slot_images, sprite_id_to_variants)
        print(f"[sprites] Manifest written ({len(sprite_id_to_variants)} sprite IDs, {total_rgba_base} 32-bit RGBA base sprites)")

        # 4. Parse b0, b1, b2 tables
        b_files = [zf.read("b0"), zf.read("b1"), zf.read("b2")]
        b0, b1, b2 = b_files

        i_a1_i_flat = unpack_ints(b1, 0, 9464)
        moves_169x14 = [i_a1_i_flat[m * 14 : (m + 1) * 14] for m in range(169)]

        game_tables = {
            "i": {
                "audio_flags": audio_flags,
                "a_s": a_s,
                "d_i": d_i,
            },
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
        (meta_dir / "game_tables.json").write_text(
            json.dumps(game_tables, ensure_ascii=False, separators=(",", ":")), encoding="utf-8"
        )
        print(f"[meta] game_tables.json written (I_a1_i: {len(moves_169x14)}x14)")

        # 5. Parse k0..k13 scene short arrays
        for k_idx in range(14):
            k_bytes = zf.read(f"k{k_idx}")
            if len(k_bytes) % 2 != 0:
                raise ValueError(f"k{k_idx} size {len(k_bytes)} not divisible by 2")
            n_shorts = len(k_bytes) // 2
            shorts = list(struct.unpack(f">{n_shorts}h", k_bytes))
            (scenes_dir / f"k{k_idx:02d}.json").write_text(
                json.dumps({"pack": k_idx, "length": n_shorts, "shorts": shorts}, separators=(",", ":")),
                encoding="utf-8",
            )
        print("[scenes_k] Exported k00.json .. k13.json")

        # 6. Parse all 12 districts (z_a1_i in b2[16906:18250])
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

            # Extract graffiti tile count (tiles == 63 or entity refs) and flag counts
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
            (levels_dir / f"district_{dist_id:02d}.json").write_text(
                json.dumps(dist_obj, ensure_ascii=False, separators=(",", ":")), encoding="utf-8"
            )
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
            print(
                f"[district {dist_id:2d}] {width:3d}x{height:2d} tiles | {mission_count} missions | "
                f"{dist_flags:2d} flags | bot={len(bot_bytes):3d}B | k{k_pack} ({k_shorts}s)"
            )

        (levels_dir / "districts.json").write_text(
            json.dumps(
                {
                    "total_districts": 12,
                    "total_missions": total_missions,
                    "total_flags": total_flags,
                    "districts": districts_summary,
                },
                ensure_ascii=False,
                indent=2,
            ),
            encoding="utf-8",
        )

        # 7. Audio
        copy_or_render_audio(
            zf=zf,
            d_i=d_i,
            audio_out=args.audio_out,
            reuse_audio=args.reuse_audio,
            render_audio=args.render_audio,
            project_root=project_root,
            jdk_dir=args.jdk,
            ffmpeg_exe_arg=args.ffmpeg,
        )

    print(
        f"\nDONE: {slot_count} sprite slots, 12 districts, {total_missions} missions, "
        f"{total_flags} flags, 14 k-packs, 17 OGG tracks."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
