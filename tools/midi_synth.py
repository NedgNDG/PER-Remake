#!/usr/bin/env python3
"""
Pure-Python + NumPy MIDI -> OGG Vorbis synthesizer for Playman Extreme Running Remake.

Uses Windows built-in C:\\Windows\\System32\\drivers\\gm.dls wave table (zero JDK,
zero FFmpeg) and soundfile (libsndfile) to encode 32 kHz stereo OGG Vorbis directly.
Falls back to a clean procedural NumPy synth if gm.dls is unavailable.
"""

from __future__ import annotations

import os
import shutil
import struct
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Dict, List, Optional, Tuple

import numpy as np
import soundfile as sf

SAMPLE_RATE = 32000
GM_DLS_PATH = Path(r"C:\Windows\System32\drivers\gm.dls")
SFX_TRACKS = {1, 2, 3}


def find_fluidsynth() -> Optional[Path]:
    """Locate bundled or installed FluidSynth executable."""
    candidates: List[Path] = []
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        candidates.append(Path(sys._MEIPASS) / "fluidsynth" / "fluidsynth.exe")
    dev_root = Path(__file__).resolve().parent.parent / "builds" / "_fluidsynth"
    if dev_root.is_dir():
        candidates.append(dev_root / "bin" / "fluidsynth.exe")
        for found in sorted(dev_root.rglob("fluidsynth.exe")):
            candidates.append(found)
    for c in candidates:
        if c.is_file():
            return c
    which = shutil.which("fluidsynth")
    return Path(which) if which else None


def _render_track_fluidsynth(
    fs_exe: Path,
    dls_path: Path,
    midi_bytes: bytes,
    is_sfx: bool,
    work_dir: Path,
    idx: int,
) -> np.ndarray:
    seq_sec, _ = parse_midi_notes(midi_bytes)
    mid_p = work_dir / f"track_{idx:02d}.mid"
    wav_p = work_dir / f"track_{idx:02d}.wav"
    mid_p.write_bytes(midi_bytes)

    cmd = [
        str(fs_exe),
        "-ni",
        "-q",
        "-F",
        str(wav_p),
        "-r",
        str(SAMPLE_RATE),
        "-g",
        "0.5",
        "-o",
        "synth.polyphony=64",
        "-o",
        "audio.file.type=wav",
        "-o",
        "audio.file.format=float",
        str(dls_path),
        str(mid_p),
    ]
    run_kw = {"capture_output": True, "text": True}
    if os.name == "nt":
        run_kw["creationflags"] = getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)
    res = subprocess.run(cmd, **run_kw)
    if res.returncode != 0 or not wav_p.is_file():
        raise RuntimeError(f"FluidSynth failed on track {idx:02d} (rc={res.returncode}): {res.stderr.strip()}")

    stereo, _sr = sf.read(str(wav_p), dtype="float32", always_2d=True)
    if stereo.shape[1] == 1:
        stereo = np.repeat(stereo, 2, axis=1)
    elif stereo.shape[1] > 2:
        stereo = stereo[:, :2]

    if not is_sfx:
        want_frames = max(int(SAMPLE_RATE * 0.2), int(round(seq_sec * SAMPLE_RATE)))
        if stereo.shape[0] > want_frames:
            stereo = stereo[:want_frames]
        elif stereo.shape[0] < want_frames:
            pad = np.zeros((want_frames - stereo.shape[0], 2), dtype=np.float32)
            stereo = np.vstack([stereo, pad])

    return _trim_and_normalize(stereo, is_sfx)


# ---------------------------------------------------------------------------
# RIFF DLS Soundbank parser (uncompressed 16-bit PCM gm.dls)
# ---------------------------------------------------------------------------

def _iter_riff_chunks(buf: bytes, start: int, end: int):
    pos = start
    while pos + 8 <= end:
        cid = buf[pos : pos + 4]
        sz = struct.unpack_from("<I", buf, pos + 4)[0]
        dstart = pos + 8
        dend = min(end, dstart + sz)
        yield cid, dstart, dend
        pos = dstart + sz + (sz & 1)


@dataclass
class DlsWave:
    sample_rate: int
    samples: np.ndarray  # float32 mono [-1, 1]
    unity_note: int = 60
    fine_tune: int = 0
    attenuation: int = 0
    loop_start: int = 0
    loop_len: int = 0


@dataclass
class DlsRegion:
    key_low: int
    key_high: int
    vel_low: int
    vel_high: int
    wave_idx: int
    unity_note: int
    fine_tune: int
    attenuation: int
    loop_start: int
    loop_len: int
    has_wsmp: bool


def _parse_wsmp(buf: bytes, start: int) -> Tuple[int, int, int, int, int]:
    cb, unity, ftune, atten, _opts, nloops = struct.unpack_from("<IHhiII", buf, start)
    lstart = 0
    llen = 0
    if nloops > 0:
        _lcb, _ltype, lstart, llen = struct.unpack_from("<IIII", buf, start + cb)
    return unity, ftune, atten, lstart, llen


class DlsSoundbank:
    def __init__(self, dls_path: Path) -> None:
        data = dls_path.read_bytes()
        if data[:4] != b"RIFF" or data[8:12] != b"DLS ":
            raise ValueError(f"Not a valid RIFF DLS file: {dls_path}")

        self.waves: List[DlsWave] = []
        self.melodic: Dict[int, List[DlsRegion]] = {}
        self.drums: List[DlsRegion] = []

        wvpl_range: Optional[Tuple[int, int]] = None
        lins_range: Optional[Tuple[int, int]] = None
        for cid, s, e in _iter_riff_chunks(data, 12, len(data)):
            if cid == b"LIST":
                ltype = data[s : s + 4]
                if ltype == b"wvpl":
                    wvpl_range = (s + 4, e)
                elif ltype == b"lins":
                    lins_range = (s + 4, e)

        if not wvpl_range or not lins_range:
            raise ValueError("Missing wvpl or lins chunks in DLS soundbank.")

        # Parse waves in wvpl order (matches ptbl cue order in gm.dls)
        for c2, s2, e2 in _iter_riff_chunks(data, wvpl_range[0], wvpl_range[1]):
            if c2 != b"LIST" or data[s2 : s2 + 4] != b"wave":
                continue
            sr = 22050
            pcm = np.zeros(1, dtype=np.float32)
            unity = 60
            ftune = 0
            atten = 0
            lstart = 0
            llen = 0
            for c3, s3, e3 in _iter_riff_chunks(data, s2 + 4, e2):
                if c3 == b"fmt ":
                    tag, ch, sr, _br, _ba, bps = struct.unpack_from("<HHIIHH", data, s3)
                    if tag != 1 or bps != 16:
                        raise ValueError(f"Unsupported DLS wave format: tag={tag} bps={bps}")
                    self._last_ch = ch
                elif c3 == b"wsmp":
                    unity, ftune, atten, lstart, llen = _parse_wsmp(data, s3)
                elif c3 == b"data":
                    raw_i16 = np.frombuffer(data, dtype="<i2", count=(e3 - s3) // 2, offset=s3)
                    if getattr(self, "_last_ch", 1) == 2 and raw_i16.size >= 2:
                        raw_i16 = raw_i16.reshape(-1, 2).mean(axis=1)
                    pcm = raw_i16.astype(np.float32) / 32768.0
            self.waves.append(DlsWave(sr, pcm, unity, ftune, atten, lstart, llen))

        # Parse instruments
        for c2, s2, e2 in _iter_riff_chunks(data, lins_range[0], lins_range[1]):
            if c2 != b"LIST" or data[s2 : s2 + 4] != b"ins ":
                continue
            bank = 0
            prog = 0
            lrgn_range: Optional[Tuple[int, int]] = None
            for c3, s3, e3 in _iter_riff_chunks(data, s2 + 4, e2):
                if c3 == b"insh":
                    _rgns, bank, prog = struct.unpack_from("<III", data, s3)
                elif c3 == b"LIST" and data[s3 : s3 + 4] == b"lrgn":
                    lrgn_range = (s3 + 4, e3)
            if not lrgn_range:
                continue
            is_drum = (bank & 0x80000000) != 0 and prog == 0
            is_gm_mel = bank == 0
            if not is_drum and not is_gm_mel:
                continue
            regions: List[DlsRegion] = []
            for c4, s4, e4 in _iter_riff_chunks(data, lrgn_range[0], lrgn_range[1]):
                if c4 != b"LIST" or data[s4 : s4 + 4] not in (b"rgn ", b"rgn2"):
                    continue
                kl, kh, vl, vh = 0, 127, 0, 127
                wave_idx = -1
                unity, ftune, atten, lstart, llen = 60, 0, 0, 0, 0
                has_wsmp = False
                for c5, s5, e5 in _iter_riff_chunks(data, s4 + 4, e4):
                    if c5 == b"rgnh":
                        kl, kh, vl, vh, _opts, _kg = struct.unpack_from("<HHHHHH", data, s5)
                    elif c5 == b"wsmp":
                        unity, ftune, atten, lstart, llen = _parse_wsmp(data, s5)
                        has_wsmp = True
                    elif c5 == b"wlnk":
                        _opts, _pg, _ch, wave_idx = struct.unpack_from("<HHII", data, s5)
                if 0 <= wave_idx < len(self.waves):
                    regions.append(
                        DlsRegion(kl, kh, vl, vh, wave_idx, unity, ftune, atten, lstart, llen, has_wsmp)
                    )
            if is_drum:
                self.drums = regions
            else:
                self.melodic[prog] = regions

    def get_region(self, is_drum: bool, prog: int, note: int, vel: int) -> Optional[DlsRegion]:
        regs = self.drums if is_drum else self.melodic.get(prog)
        if not regs:
            return None
        for r in regs:
            if r.key_low <= note <= r.key_high and r.vel_low <= vel <= r.vel_high:
                return r
        for r in regs:
            if r.key_low <= note <= r.key_high:
                return r
        return regs[0]


# ---------------------------------------------------------------------------
# SMF MIDI parser
# ---------------------------------------------------------------------------

def _read_vlq(buf: bytes, pos: int) -> Tuple[int, int]:
    val = 0
    while True:
        b = buf[pos]
        pos += 1
        val = (val << 7) | (b & 0x7F)
        if not (b & 0x80):
            return val, pos


@dataclass
class NoteEvent:
    start_sec: float
    end_sec: float
    ch: int
    prog: int
    note: int
    vel: int
    ch_vol: float
    ch_pan: float
    bends: List[Tuple[float, float]]  # (time_sec, semitones)
    vol_curve: List[Tuple[float, float]] = field(default_factory=list)  # (time_sec, linear vol*expr)


def parse_midi_notes(midi_bytes: bytes) -> Tuple[float, List[NoteEvent]]:
    if midi_bytes[:4] != b"MThd":
        raise ValueError("Invalid MIDI header (expected MThd)")
    _hdr_len, _fmt, ntrks, div = struct.unpack_from(">IHHH", midi_bytes, 4)
    if div & 0x8000:
        raise ValueError("SMPTE MIDI time division not supported")
    ppqn = div

    raw_events: List[Tuple[int, int, str, tuple]] = []
    seq_order = 0
    pos = 14
    for _ in range(ntrks):
        tag, tlen = struct.unpack_from(">4sI", midi_bytes, pos)
        pos += 8
        end = pos + tlen
        if tag != b"MTrk":
            pos = end
            continue
        tick = 0
        running = 0
        while pos < end:
            delta, pos = _read_vlq(midi_bytes, pos)
            tick += delta
            b = midi_bytes[pos]
            if b & 0x80:
                status = b
                pos += 1
                if status < 0xF0:
                    running = status
            else:
                status = running
            if status == 0xFF:
                mtype = midi_bytes[pos]
                pos += 1
                mlen, pos = _read_vlq(midi_bytes, pos)
                mdata = midi_bytes[pos : pos + mlen]
                pos += mlen
                if mtype == 0x51 and len(mdata) == 3:
                    tempo = (mdata[0] << 16) | (mdata[1] << 8) | mdata[2]
                    raw_events.append((tick, seq_order, "tempo", (tempo,)))
            elif status in (0xF0, 0xF7):
                slen, pos = _read_vlq(midi_bytes, pos)
                pos += slen
            else:
                etype = status & 0xF0
                ch = status & 0x0F
                if etype == 0xC0:
                    prog = midi_bytes[pos]
                    pos += 1
                    raw_events.append((tick, seq_order, "prog", (ch, prog)))
                elif etype == 0xD0:
                    pos += 1
                else:
                    d1 = midi_bytes[pos]
                    d2 = midi_bytes[pos + 1]
                    pos += 2
                    if etype == 0x90 and d2 > 0:
                        raw_events.append((tick, seq_order, "on", (ch, d1, d2)))
                    elif etype == 0x80 or (etype == 0x90 and d2 == 0):
                        raw_events.append((tick, seq_order, "off", (ch, d1)))
                    elif etype == 0xB0:
                        raw_events.append((tick, seq_order, "cc", (ch, d1, d2)))
                    elif etype == 0xE0:
                        bend_val = ((d2 << 7) | d1) - 8192
                        raw_events.append((tick, seq_order, "bend", (ch, bend_val)))
            seq_order += 1
        pos = end

    raw_events.sort(key=lambda x: (x[0], x[1]))

    tempo_us = 500000.0
    prev_tick = 0
    cur_sec = 0.0

    ch_prog = [0] * 16
    ch_vol = [100.0 / 127.0] * 16
    ch_expr = [1.0] * 16
    ch_pan = [0.5] * 16
    ch_rpn_msb = [127] * 16
    ch_rpn_lsb = [127] * 16
    ch_bend_range = [2.0] * 16
    ch_bend_semi = [0.0] * 16

    active: Dict[Tuple[int, int], List[NoteEvent]] = {}
    notes: List[NoteEvent] = []

    for tick, _ord, kind, payload in raw_events:
        if tick > prev_tick:
            cur_sec += (tick - prev_tick) * (tempo_us / 1_000_000.0) / ppqn
            prev_tick = tick

        if kind == "tempo":
            tempo_us = float(payload[0])
        elif kind == "prog":
            ch_prog[payload[0]] = payload[1]
        elif kind == "cc":
            ch, cc, val = payload
            if cc == 7:
                ch_vol[ch] = val / 127.0
                eff = ch_vol[ch] * ch_expr[ch]
                for (ac, _an), stack in active.items():
                    if ac == ch:
                        for ne in stack:
                            ne.vol_curve.append((cur_sec, eff))
            elif cc == 11:
                ch_expr[ch] = val / 127.0
                eff = ch_vol[ch] * ch_expr[ch]
                for (ac, _an), stack in active.items():
                    if ac == ch:
                        for ne in stack:
                            ne.vol_curve.append((cur_sec, eff))
            elif cc == 10:
                ch_pan[ch] = val / 127.0
            elif cc in (120, 123):
                for (ac, an) in list(active.keys()):
                    if ac == ch:
                        for ne in active.pop((ac, an), []):
                            ne.end_sec = max(ne.start_sec + 0.01, cur_sec)
                            notes.append(ne)
            elif cc == 101:
                ch_rpn_msb[ch] = val
            elif cc == 100:
                ch_rpn_lsb[ch] = val
            elif cc == 6 and ch_rpn_msb[ch] == 0 and ch_rpn_lsb[ch] == 0:
                ch_bend_range[ch] = float(val)
            elif cc == 38 and ch_rpn_msb[ch] == 0 and ch_rpn_lsb[ch] == 0:
                ch_bend_range[ch] = float(int(ch_bend_range[ch])) + val / 100.0
        elif kind == "bend":
            ch, bval = payload
            semi = (bval / 8192.0) * ch_bend_range[ch]
            ch_bend_semi[ch] = semi
            for (ac, _an), stack in active.items():
                if ac == ch:
                    for ne in stack:
                        ne.bends.append((cur_sec, semi))
        elif kind == "on":
            ch, note, vel = payload
            eff = ch_vol[ch] * ch_expr[ch]
            ne = NoteEvent(
                start_sec=cur_sec,
                end_sec=cur_sec,
                ch=ch,
                prog=ch_prog[ch],
                note=note,
                vel=vel,
                ch_vol=eff,
                ch_pan=ch_pan[ch],
                bends=[(cur_sec, ch_bend_semi[ch])],
                vol_curve=[(cur_sec, eff)],
            )
            active.setdefault((ch, note), []).append(ne)
        elif kind == "off":
            ch, note = payload
            stack = active.get((ch, note))
            if stack:
                ne = stack.pop(0)
                ne.end_sec = max(ne.start_sec + 0.01, cur_sec)
                notes.append(ne)

    total_sec = cur_sec
    for stack in active.values():
        for ne in stack:
            ne.end_sec = max(ne.start_sec + 0.05, total_sec)
            notes.append(ne)

    return total_sec, notes


# ---------------------------------------------------------------------------
# Vectorized NumPy renderer (DLS + procedural fallback)
# ---------------------------------------------------------------------------

def _render_procedural_note(
    n_samples: int,
    t: np.ndarray,
    is_drum: bool,
    note: int,
    bends_arr: np.ndarray,
) -> np.ndarray:
    if is_drum:
        if note in (35, 36):  # kick
            freq = 130.0 * np.exp(-t * 28.0) + 42.0
            phase = 2.0 * np.pi * np.cumsum(freq) / SAMPLE_RATE
            return (np.sin(phase) * np.exp(-t * 14.0)).astype(np.float32)
        if note in (38, 40):  # snare
            rng = np.random.default_rng(note)
            noise = rng.standard_normal(n_samples).astype(np.float32)
            body = np.sin(2.0 * np.pi * 190.0 * t).astype(np.float32) * np.exp(-t * 25.0)
            return (noise * np.exp(-t * 18.0) * 0.65 + body * 0.45).astype(np.float32)
        if note == 39:  # clap
            rng = np.random.default_rng(39)
            noise = rng.standard_normal(n_samples).astype(np.float32)
            return (noise * np.exp(-t * 16.0) * 0.6).astype(np.float32)
        rng = np.random.default_rng(note)
        noise = rng.standard_normal(n_samples).astype(np.float32)
        return (noise * np.exp(-t * 45.0) * 0.35).astype(np.float32)

    freq = 440.0 * (2.0 ** ((note - 69.0 + bends_arr) / 12.0))
    phase = np.cumsum(freq) / SAMPLE_RATE
    saw = 2.0 * (phase - np.floor(phase + 0.5))
    return (0.5 * saw + 0.5 * np.sin(2.0 * np.pi * phase)).astype(np.float32)


def _trim_and_normalize(stereo: np.ndarray, is_sfx: bool) -> np.ndarray:
    if is_sfx:
        mag = np.max(np.abs(stereo), axis=1)
        loud_idx = np.flatnonzero(mag > (64.0 / 32768.0))
        if loud_idx.size > 0:
            keep = min(stereo.shape[0], int(loud_idx[-1]) + int(np.ceil(SAMPLE_RATE * 0.25)))
            stereo = stereo[: max(100, keep)]

    peak = float(np.max(np.abs(stereo))) if stereo.size else 0.0
    if peak < 1e-6:
        return stereo
    target_peak = 28000.0 / 32768.0  # -1.3 dBFS
    gain = min(3.5, target_peak / peak)
    stereo = stereo * gain

    total = stereo.shape[0]
    fade_in = min(total // 10, int(SAMPLE_RATE * 0.002))
    if fade_in > 1:
        stereo[:fade_in] *= np.linspace(0.0, 1.0, fade_in, dtype=np.float32)[:, None]
    if is_sfx:
        fade_out = min(total // 10, int(SAMPLE_RATE * 0.015))
        if fade_out > 1:
            stereo[-fade_out:] *= np.linspace(1.0, 0.0, fade_out, dtype=np.float32)[:, None]

    return np.clip(stereo, -1.0, 1.0)


def render_midi_to_stereo(
    midi_bytes: bytes,
    soundbank: Optional[DlsSoundbank],
    is_sfx: bool,
) -> np.ndarray:
    seq_sec, notes = parse_midi_notes(midi_bytes)
    render_sec = max(0.8, seq_sec + 0.6) if is_sfx else max(0.2, seq_sec)
    total_frames = int(np.ceil(render_sec * SAMPLE_RATE))
    stereo = np.zeros((total_frames, 2), dtype=np.float32)

    for ne in notes:
        is_drum = ne.ch == 9
        dur = max(0.01, ne.end_sec - ne.start_sec)
        rel_tail = 0.35 if is_drum else 0.08
        start_i = int(ne.start_sec * SAMPLE_RATE)
        if start_i >= total_frames:
            continue
        raw_len = int((dur + rel_tail) * SAMPLE_RATE)
        end_i = min(total_frames, start_i + raw_len)
        n = end_i - start_i
        if n <= 1:
            continue

        # Velocity & channel gain (GM squared curves + dynamic CC 7 / CC 11 automation)
        vel_gain = (ne.vel / 127.0) ** 2.0
        amp = vel_gain * 0.45
        pan_l = float(np.cos(ne.ch_pan * np.pi * 0.5))
        pan_r = float(np.sin(ne.ch_pan * np.pi * 0.5))

        # Pitch bend curve in semitones
        if len(ne.bends) == 1:
            bend_semi = ne.bends[0][1]
            bends_arr = None
        else:
            bt = np.array([b[0] - ne.start_sec for b in ne.bends], dtype=np.float64)
            bv = np.array([b[1] for b in ne.bends], dtype=np.float64)
            t_abs = np.arange(n, dtype=np.float64) / SAMPLE_RATE
            bends_arr = np.interp(t_abs, bt, bv)
            bend_semi = 0.0

        sig: Optional[np.ndarray] = None
        if soundbank is not None:
            reg = soundbank.get_region(is_drum, ne.prog, ne.note, ne.vel)
            if reg is not None:
                wave = soundbank.waves[reg.wave_idx]
                unity = reg.unity_note if reg.has_wsmp else wave.unity_note
                ftune = reg.fine_tune if reg.has_wsmp else wave.fine_tune
                atten = reg.attenuation if reg.has_wsmp else wave.attenuation
                lstart = reg.loop_start if reg.has_wsmp else wave.loop_start
                llen = reg.loop_len if reg.has_wsmp else wave.loop_len
                if atten != 0:
                    amp *= 10.0 ** (atten / (655360.0 * 20.0))

                base_semi = (ne.note - unity) + (ftune / 100.0)
                sr_ratio = wave.sample_rate / float(SAMPLE_RATE)
                if bends_arr is None:
                    step = sr_ratio * (2.0 ** ((base_semi + bend_semi) / 12.0))
                    idx = np.arange(n, dtype=np.float64) * step
                else:
                    steps = sr_ratio * (2.0 ** ((base_semi + bends_arr) / 12.0))
                    idx = np.cumsum(steps)

                wsamples = wave.samples
                wlen = wsamples.size
                if llen > 1 and (lstart + llen) <= wlen:
                    over = idx >= (lstart + llen)
                    if np.any(over):
                        idx[over] = lstart + np.mod(idx[over] - lstart, float(llen))
                    sig = np.interp(idx, np.arange(wlen, dtype=np.float64), wsamples).astype(np.float32)
                else:
                    valid = idx < (wlen - 1)
                    if not np.any(valid):
                        continue
                    valid_n = int(np.count_nonzero(valid))
                    idx_v = idx[:valid_n]
                    sig = np.interp(idx_v, np.arange(wlen, dtype=np.float64), wsamples).astype(np.float32)
                    n = valid_n
                    end_i = start_i + n

        if sig is None:
            t_arr = np.arange(n, dtype=np.float32) / SAMPLE_RATE
            b_eff = np.full(n, bend_semi, dtype=np.float32) if bends_arr is None else bends_arr.astype(np.float32)
            sig = _render_procedural_note(n, t_arr, is_drum, ne.note, b_eff)

        # Smooth ADSR envelope (5 ms attack + short release tail)
        atk = min(n, int(0.005 * SAMPLE_RATE))
        if atk > 1:
            sig[:atk] *= np.linspace(0.0, 1.0, atk, dtype=np.float32)
        if not is_drum:
            note_off_i = int(dur * SAMPLE_RATE)
            if note_off_i < n:
                rel_n = n - note_off_i
                sig[note_off_i:] *= np.linspace(1.0, 0.0, rel_n, dtype=np.float32) ** 1.5
        elif n > 16:
            fade = min(n, int(0.015 * SAMPLE_RATE))
            sig[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)

        if len(ne.vol_curve) > 1:
            vt = np.array([v[0] - ne.start_sec for v in ne.vol_curve], dtype=np.float64)
            vv = np.array([v[1] for v in ne.vol_curve], dtype=np.float64)
            t_v = np.arange(n, dtype=np.float64) / SAMPLE_RATE
            v_arr = np.interp(t_v, vt, vv).astype(np.float32)
            sig *= (v_arr * v_arr) * amp
        else:
            sig *= (ne.ch_vol * ne.ch_vol) * amp
        stereo[start_i:end_i, 0] += sig * pan_l
        stereo[start_i:end_i, 1] += sig * pan_r

    return _trim_and_normalize(stereo, is_sfx)


def render_all_tracks_to_ogg(
    s_data: bytes,
    d_i: List[int],
    audio_out: Path,
    log_cb: Callable[[str], None] = print,
    progress_cb: Optional[Callable[[int, int], None]] = None,
) -> int:
    audio_out.mkdir(parents=True, exist_ok=True)
    offsets = list(d_i[4:21]) + [len(s_data)]

    fs_exe = find_fluidsynth()
    use_fluidsynth = fs_exe is not None and GM_DLS_PATH.is_file()
    soundbank: Optional[DlsSoundbank] = None

    if use_fluidsynth:
        log_cb(f"[audio] Using FluidSynth ({fs_exe.name}) + Windows GM DLS ({GM_DLS_PATH.name})")
    elif os.name == "nt" and GM_DLS_PATH.is_file():
        try:
            soundbank = DlsSoundbank(GM_DLS_PATH)
            log_cb(f"[audio] FluidSynth unavailable; using NumPy DLS fallback ({len(soundbank.waves)} waves)")
        except Exception as exc:
            log_cb(f"[audio] Warning: gm.dls failed ({exc}); using procedural fallback synth.")
    else:
        log_cb("[audio] gm.dls not found; using procedural fallback synth.")

    with tempfile.TemporaryDirectory(prefix="playman_fs_") as fs_td:
        fs_dir = Path(fs_td)
        for idx in range(17):
            midi_bytes = s_data[offsets[idx] : offsets[idx + 1]]
            is_sfx = idx in SFX_TRACKS
            if use_fluidsynth and fs_exe is not None:
                try:
                    stereo = _render_track_fluidsynth(fs_exe, GM_DLS_PATH, midi_bytes, is_sfx, fs_dir, idx)
                except Exception as exc:
                    log_cb(f"[audio] FluidSynth fallback on track_{idx:02d}: {exc}")
                    if soundbank is None and GM_DLS_PATH.is_file():
                        try:
                            soundbank = DlsSoundbank(GM_DLS_PATH)
                        except Exception:
                            soundbank = None
                    stereo = render_midi_to_stereo(midi_bytes, soundbank, is_sfx)
            else:
                stereo = render_midi_to_stereo(midi_bytes, soundbank, is_sfx)

            ogg_path = audio_out / f"track_{idx:02d}.ogg"
            # Write in 16k-frame chunks to avoid libsndfile Vorbis single-shot buffer crash on long tracks
            with sf.SoundFile(
                str(ogg_path),
                mode="w",
                samplerate=SAMPLE_RATE,
                channels=2,
                format="OGG",
                subtype="VORBIS",
            ) as out_f:
                chunk = 16384
                for pos in range(0, stereo.shape[0], chunk):
                    out_f.write(stereo[pos : pos + chunk])
            if not ogg_path.is_file() or ogg_path.stat().st_size <= 1000:
                raise RuntimeError(f"Generated OGG invalid or too small: {ogg_path}")
            if progress_cb:
                progress_cb(idx + 1, 17)

    backend = "FluidSynth + gm.dls" if use_fluidsynth else ("NumPy DLS" if soundbank else "procedural")
    log_cb(f"[audio] Synthesized 17 OGG Vorbis tracks ({backend}) to {audio_out}")
    return 17
