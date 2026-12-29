#!/usr/bin/env python3
"""
Pure-Python Godot 4.8 PCK v4 merger & Win32 PE icon patcher.

Injects raw PNG sprite atlases, JSON metadata/levels, OGG Vorbis tracks, and
the JAR-extracted Playman icon into a clean-room pre-exported Godot 4.8 Windows
shell without requiring Godot Editor or any external tools.
"""

from __future__ import annotations

import ctypes
import errno
import hashlib
import lzma
import os
import shutil
import struct
import tempfile
import time
from ctypes import wintypes
from pathlib import Path
from typing import Callable, Dict, List, Optional, Tuple


def _is_transient_lock(exc: BaseException) -> bool:
    if isinstance(exc, PermissionError):
        return True
    if isinstance(exc, OSError):
        return getattr(exc, "winerror", None) in (5, 32, 33) or exc.errno == errno.EACCES
    return False


def _retry_win_io(fn: Callable, retries: int = 16, delay: float = 0.25):
    last_exc: Optional[BaseException] = None
    for attempt in range(retries):
        try:
            return fn()
        except OSError as exc:
            if not _is_transient_lock(exc) or attempt + 1 >= retries:
                raise
            last_exc = exc
            time.sleep(delay)
    if last_exc is not None:
        raise last_exc


# ---------------------------------------------------------------------------
# Godot 4.8 PCK v4 reader/writer (supports flags=2 PACK_REL_FILEBASE)
# ---------------------------------------------------------------------------

def _align(val: int, boundary: int) -> int:
    rem = val % boundary
    return val if rem == 0 else val + (boundary - rem)


def parse_pck_v4(pck_bytes: bytes) -> Tuple[bytearray, int, int, List[Tuple[str, bytes, int]]]:
    if len(pck_bytes) < 104:
        raise ValueError("PCK too small")
    magic, pack_ver, _maj, _min, _pat, flags, file_base, dir_offset = struct.unpack_from("<4sIIIIIQQ", pck_bytes, 0)
    if magic != b"GDPC":
        raise ValueError(f"Invalid PCK magic: {magic!r}")
    if pack_ver < 3:
        raise ValueError(f"Unsupported PCK version: {pack_ver} (expected 3 or 4)")

    rel_base = bool(flags & 2)
    header = bytearray(pck_bytes[:file_base])

    pos = dir_offset
    file_count = struct.unpack_from("<I", pck_bytes, pos)[0]
    pos += 4

    entries: List[Tuple[str, bytes, int]] = []
    for _ in range(file_count):
        plen = struct.unpack_from("<I", pck_bytes, pos)[0]
        pos += 4
        path = pck_bytes[pos : pos + plen].rstrip(b"\x00").decode("utf-8")
        pos += plen
        ofs, sz = struct.unpack_from("<QQ", pck_bytes, pos)
        pos += 16
        pos += 16  # md5
        fflags = struct.unpack_from("<I", pck_bytes, pos)[0]
        pos += 4
        abs_ofs = (file_base + ofs) if rel_base else ofs
        payload = pck_bytes[abs_ofs : abs_ofs + sz]
        entries.append((path, payload, fflags))

    return header, flags, file_base, entries


def merge_pck_v4(base_pck_bytes: bytes, extra_files: Dict[str, bytes]) -> bytes:
    header, flags, file_base, existing = parse_pck_v4(base_pck_bytes)
    rel_base = bool(flags & 2)

    file_map: Dict[str, Tuple[bytes, int]] = {}
    for path, data, fflags in existing:
        file_map[path] = (data, fflags)
    for path, data in extra_files.items():
        clean_path = path.replace("\\", "/").lstrip("/")
        file_map[clean_path] = (data, 0)

    out = bytearray(header)
    if len(out) < file_base:
        out.extend(b"\x00" * (file_base - len(out)))
    else:
        file_base = _align(len(out), 16)
        if len(out) < file_base:
            out.extend(b"\x00" * (file_base - len(out)))

    dir_records: List[Tuple[bytes, int, int, bytes, int]] = []
    for path in sorted(file_map.keys()):
        data, fflags = file_map[path]
        pad_len = _align(len(out), 16) - len(out)
        if pad_len:
            out.extend(b"\x00" * pad_len)

        abs_ofs = len(out)
        rec_ofs = (abs_ofs - file_base) if rel_base else abs_ofs
        out.extend(data)
        md5 = hashlib.md5(data).digest()

        path_b = path.encode("utf-8")
        padded_path_len = _align(len(path_b) + 1, 4)
        padded_path = path_b + b"\x00" * (padded_path_len - len(path_b))
        dir_records.append((padded_path, rec_ofs, len(data), md5, fflags))

    pad_dir = _align(len(out), 16) - len(out)
    if pad_dir:
        out.extend(b"\x00" * pad_dir)
    dir_offset = len(out)

    out.extend(struct.pack("<I", len(dir_records)))
    for padded_path, rec_ofs, sz, md5, fflags in dir_records:
        out.extend(struct.pack("<I", len(padded_path)))
        out.extend(padded_path)
        out.extend(struct.pack("<QQ", rec_ofs, sz))
        out.extend(md5)
        out.extend(struct.pack("<I", fflags))

    # Update file_base (offset 24) and dir_offset (offset 32)
    struct.pack_into("<QQ", out, 24, file_base, dir_offset)
    return bytes(out)


# ---------------------------------------------------------------------------
# Win32 PE icon resource patcher (runs BEFORE appending PCK overlay!)
# ---------------------------------------------------------------------------

def patch_windows_exe_icon(exe_path: Path, ico_bytes: bytes, log_cb: Callable[[str], None] = print) -> bool:
    if not hasattr(ctypes, "windll"):
        return False
    try:
        reserved, img_type, count = struct.unpack_from("<HHH", ico_bytes, 0)
        if reserved != 0 or img_type != 1 or count <= 0:
            log_cb("[win] Warning: invalid ICO header, keeping shell icon.")
            return False

        RT_ICON = 3
        RT_GROUP_ICON = 14
        LANG_NEUTRAL = 0
        LANG_EN_US = 1033

        kernel32 = ctypes.windll.kernel32
        kernel32.BeginUpdateResourceW.argtypes = [wintypes.LPCWSTR, wintypes.BOOL]
        kernel32.BeginUpdateResourceW.restype = wintypes.HANDLE
        kernel32.UpdateResourceW.argtypes = [
            wintypes.HANDLE,
            wintypes.LPCWSTR,
            wintypes.LPCWSTR,
            wintypes.WORD,
            ctypes.c_void_p,
            wintypes.DWORD,
        ]
        kernel32.UpdateResourceW.restype = wintypes.BOOL
        kernel32.EndUpdateResourceW.argtypes = [wintypes.HANDLE, wintypes.BOOL]
        kernel32.EndUpdateResourceW.restype = wintypes.BOOL

        def make_int_res(res_id: int) -> wintypes.LPCWSTR:
            return ctypes.cast(res_id, wintypes.LPCWSTR)

        # Build GRPICONDIR and collect RT_ICON payloads
        grp = bytearray(struct.pack("<HHH", 0, 1, count))
        icon_blobs: List[Tuple[int, bytes]] = []
        for idx in range(count):
            off = 6 + idx * 16
            b_w, b_h, b_cc, b_res, w_planes, w_bpp, dw_bytes, dw_img_off = struct.unpack_from("<BBBBHHII", ico_bytes, off)
            blob = ico_bytes[dw_img_off : dw_img_off + dw_bytes]
            icon_id = idx + 1
            grp.extend(struct.pack("<BBBBHHIH", b_w, b_h, b_cc, b_res, w_planes, w_bpp, dw_bytes, icon_id))
            icon_blobs.append((icon_id, blob))

        handle = None
        for attempt in range(8):
            handle = kernel32.BeginUpdateResourceW(str(exe_path), False)
            if handle:
                break
            if attempt + 1 < 8:
                time.sleep(0.2)
        if not handle:
            log_cb("[win] Warning: BeginUpdateResourceW failed, keeping shell icon.")
            return False

        ok_all = True
        grp_bytes = bytes(grp)
        # Update RT_ICON entries in EN-US (1033) matching Godot template resources
        for icon_id, blob in icon_blobs:
            buf = ctypes.create_string_buffer(blob, len(blob))
            if not kernel32.UpdateResourceW(handle, make_int_res(RT_ICON), make_int_res(icon_id), LANG_EN_US, buf, len(blob)):
                ok_all = False

        # Try updating group icon ID 1 in EN-US (Godot Windows template default) and neutral fallback
        gbuf = ctypes.create_string_buffer(grp_bytes, len(grp_bytes))
        if not kernel32.UpdateResourceW(handle, make_int_res(RT_GROUP_ICON), make_int_res(1), LANG_EN_US, gbuf, len(grp_bytes)):
            ok_all = False
        kernel32.UpdateResourceW(handle, make_int_res(RT_GROUP_ICON), make_int_res(1), LANG_NEUTRAL, gbuf, len(grp_bytes))

        ended = False
        for attempt in range(8):
            if kernel32.EndUpdateResourceW(handle, False):
                ended = True
                break
            if attempt + 1 < 8:
                time.sleep(0.2)
        if not ended:
            log_cb("[win] Warning: EndUpdateResourceW failed, keeping shell icon.")
            return False
        if ok_all:
            log_cb(f"[win] Patched EXE icon ({count} sizes).")
        return ok_all
    except Exception as exc:
        log_cb(f"[win] Warning: icon patch skipped ({exc}).")
        return False


def build_windows_exe(
    shell_exe_xz: Path,
    shell_pck_xz: Path,
    extra_files: Dict[str, bytes],
    ico_bytes: Optional[bytes],
    out_exe: Path,
    log_cb: Callable[[str], None] = print,
) -> Path:
    out_exe.parent.mkdir(parents=True, exist_ok=True)
    tmp_dest = out_exe.with_name(out_exe.name + ".tmp")

    # Stage as a non-.exe file inside a private temp directory so Explorer and
    # Windows Defender do not scan-lock the half-written executable between
    # icon patching and PCK overlay append.
    with tempfile.TemporaryDirectory(prefix="playman_win_pack_") as tmp_dir:
        stage_bin = Path(tmp_dir) / "playman_stage.bin"

        log_cb("[win] Decompressing Godot Windows engine shell...")
        exe_bytes = lzma.decompress(shell_exe_xz.read_bytes())
        stage_bin.write_bytes(exe_bytes)

        if ico_bytes:
            patch_windows_exe_icon(stage_bin, ico_bytes, log_cb=log_cb)

        log_cb(f"[win] Merging {len(extra_files)} extracted assets into PCK v4...")
        base_pck = lzma.decompress(shell_pck_xz.read_bytes())
        merged_pck = merge_pck_v4(base_pck, extra_files)

        def _append_pck() -> None:
            with stage_bin.open("ab") as f:
                f.write(merged_pck)
                f.write(struct.pack("<Q4s", len(merged_pck), b"GDPC"))

        _retry_win_io(_append_pck)

        try:
            shutil.copy2(stage_bin, tmp_dest)
            _retry_win_io(lambda: os.replace(tmp_dest, out_exe))
        except OSError as exc:
            try:
                if tmp_dest.exists():
                    tmp_dest.unlink()
            except OSError:
                pass
            if _is_transient_lock(exc):
                raise PermissionError(
                    f"Cannot write {out_exe}: file is locked by another process "
                    "(close the game if it is running and try again)."
                ) from exc
            raise

    log_cb(f"[win] Built {out_exe} ({out_exe.stat().st_size:,} bytes)")
    return out_exe
