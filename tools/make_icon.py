#!/usr/bin/env python3
"""Generate crisp Playman Extreme Running game icon (icon.png + multi-size icon.ico)
using pure Python stdlib from extracted Playman head sprite (sid 159)."""

import json
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = os.path.join(ROOT, "assets", "raw_extracted", "sprites", "sprites_manifest.json")
ATLAS_G2 = os.path.join(ROOT, "assets", "raw_extracted", "sprites", "atlas_g2.png")
OUT_PNG = os.path.join(ROOT, "assets", "icon.png")
OUT_ICO = os.path.join(ROOT, "assets", "icon.ico")


def read_png_rgba(path):
    data = open(path, "rb").read()
    p = 8
    idat = b""
    w = h = bd = ct = 0
    while p < len(data):
        length = struct.unpack(">I", data[p:p + 4])[0]
        ctype = data[p + 4:p + 8]
        body = data[p + 8:p + 8 + length]
        p += 12 + length
        if ctype == b"IHDR":
            w, h, bd, ct = struct.unpack(">IIBB", body[:10])
        elif ctype == b"IDAT":
            idat += body
    assert bd == 8 and ct == 6, f"Expected 8-bit RGBA PNG, got bd={bd} ct={ct}"
    raw = zlib.decompress(idat)
    bpp = 4
    stride = w * bpp
    out = bytearray(h * stride)
    prev = bytearray(stride)
    pos = 0
    for y in range(h):
        ft = raw[pos]
        pos += 1
        row = bytearray(raw[pos:pos + stride])
        pos += stride
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if ft == 1:
                row[i] = (row[i] + a) & 255
            elif ft == 2:
                row[i] = (row[i] + b) & 255
            elif ft == 3:
                row[i] = (row[i] + ((a + b) >> 1)) & 255
            elif ft == 4:
                pa = abs(b - c)
                pb = abs(a - c)
                pc = abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 255
        out[y * stride:(y + 1) * stride] = row
        prev = row
    return w, h, out


def encode_png_rgba(w, h, rgba):
    def chunk(ctype, body):
        return struct.pack(">I", len(body)) + ctype + body + struct.pack(">I", zlib.crc32(ctype + body) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + bytes(rgba[y * w * 4:(y + 1) * w * 4]) for y in range(h))
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def rounded_rect_sdf(px, py, size, radius):
    half = size * 0.5
    dx = abs(px - half) - (half - radius)
    dy = abs(py - half) - (half - radius)
    ox = max(dx, 0.0)
    oy = max(dy, 0.0)
    return (ox * ox + oy * oy) ** 0.5 + min(max(dx, dy), 0.0) - radius


def downsample_box(src_w, src_h, src_rgba, dst_size):
    out = bytearray(dst_size * dst_size * 4)
    sx_ratio = src_w / dst_size
    sy_ratio = src_h / dst_size
    for dy in range(dst_size):
        y0 = int(dy * sy_ratio)
        y1 = max(y0 + 1, min(src_h, int(round((dy + 1) * sy_ratio))))
        for dx in range(dst_size):
            x0 = int(dx * sx_ratio)
            x1 = max(x0 + 1, min(src_w, int(round((dx + 1) * sx_ratio))))
            ra = ga = ba = aa = 0.0
            cnt = 0.0
            for sy in range(y0, y1):
                for sx in range(x0, x1):
                    si = (sy * src_w + sx) * 4
                    a = src_rgba[si + 3] / 255.0
                    ra += src_rgba[si] * a
                    ga += src_rgba[si + 1] * a
                    ba += src_rgba[si + 2] * a
                    aa += a
                    cnt += 1.0
            di = (dy * dst_size + dx) * 4
            if aa > 0.001:
                out[di] = min(255, int(round(ra / aa)))
                out[di + 1] = min(255, int(round(ga / aa)))
                out[di + 2] = min(255, int(round(ba / aa)))
                out[di + 3] = min(255, int(round((aa / cnt) * 255.0)))
    return out


def render_icon(size, head_w, head_h, head_px):
    out = bytearray(size * size * 4)
    radius = size * 0.20
    border = max(1.0, size * 0.055)
    inner_border = max(1.0, size * 0.025)

    # Background rounded badge (#FF400E orange, #2A1815 dark outer border, crisp white inner highlight)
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
                # Subtle energetic vertical orange gradient (#FF5218 -> #E53005)
                t = y / max(1, size - 1)
                r = int(0xFF * (1 - t) + 0xDE * t)
                g = int(0x52 * (1 - t) + 0x2C * t)
                b = int(0x18 * (1 - t) + 0x05 * t)
                col = (r, g, b)
            out[idx] = col[0]
            out[idx + 1] = col[1]
            out[idx + 2] = col[2]
            out[idx + 3] = alpha

    # Scale Playman's head (sid 159) with crisp nearest-neighbor pixel look
    pad = size * 0.13
    max_dim = size - pad * 2.0
    scale = min(max_dim / head_w, max_dim / head_h)
    dw = int(round(head_w * scale))
    dh = int(round(head_h * scale))
    ox = (size - dw) // 2
    oy = (size - dh) // 2 + max(1, size // 64)

    # First pass: subtle dark drop shadow offset
    sh_off = max(1, size // 32)
    for y in range(dh):
        sy = min(head_h - 1, int(y / scale))
        for x in range(dw):
            sx = min(head_w - 1, int(x / scale))
            si = (sy * head_w + sx) * 4
            sa = head_px[si + 3]
            if sa < 128:
                continue
            tx = ox + x + sh_off
            ty = oy + y + sh_off
            if 0 <= tx < size and 0 <= ty < size:
                di = (ty * size + tx) * 4
                if out[di + 3] > 0:
                    out[di] = int(out[di] * 0.42)
                    out[di + 1] = int(out[di + 1] * 0.42)
                    out[di + 2] = int(out[di + 2] * 0.42)

    # Second pass: composite crisp Playman head
    for y in range(dh):
        sy = min(head_h - 1, int(y / scale))
        for x in range(dw):
            sx = min(head_w - 1, int(x / scale))
            si = (sy * head_w + sx) * 4
            sa = head_px[si + 3]
            if sa < 16:
                continue
            tx = ox + x
            ty = oy + y
            if 0 <= tx < size and 0 <= ty < size:
                di = (ty * size + tx) * 4
                if sa >= 240:
                    out[di] = head_px[si]
                    out[di + 1] = head_px[si + 1]
                    out[di + 2] = head_px[si + 2]
                    out[di + 3] = 255
                else:
                    a = sa / 255.0
                    out[di] = int(head_px[si] * a + out[di] * (1.0 - a))
                    out[di + 1] = int(head_px[si + 1] * a + out[di + 1] * (1.0 - a))
                    out[di + 2] = int(head_px[si + 2] * a + out[di + 2] * (1.0 - a))
                    out[di + 3] = max(out[di + 3], sa)

    # Return raw RGBA buffer for high-quality box downsampling
    return out


def write_ico(path, png_entries):
    header = struct.pack("<HHH", 0, 1, len(png_entries))
    offset = 6 + 16 * len(png_entries)
    dirs = []
    blobs = []
    for sz, blob in png_entries:
        dim = 0 if sz >= 256 else sz
        dirs.append(struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(blob), offset))
        blobs.append(blob)
        offset += len(blob)
    with open(path, "wb") as f:
        f.write(header)
        for d in dirs:
            f.write(d)
        for b in blobs:
            f.write(b)


def main():
    manifest = json.load(open(MANIFEST, "r", encoding="utf-8"))
    slot = manifest["sprite_id_to_variants"]["159"]["0"]
    sm = manifest["slots"][str(slot)]
    sx, sy, sw, sh = sm["x"], sm["y"], sm["w"], sm["h"]

    aw, ah, apx = read_png_rgba(ATLAS_G2)
    head_px = bytearray(sw * sh * 4)
    for y in range(sh):
        for x in range(sw):
            si = ((sy + y) * aw + (sx + x)) * 4
            di = (y * sw + x) * 4
            head_px[di:di + 4] = apx[si:si + 4]

    master_rgba = render_icon(256, sw, sh, head_px)
    master_png = encode_png_rgba(256, 256, master_rgba)
    open(OUT_PNG, "wb").write(master_png)

    sizes = [16, 32, 48, 64, 128, 256]
    entries = []
    for s in sizes:
        if s == 256:
            entries.append((s, master_png))
        else:
            ds = downsample_box(256, 256, master_rgba, s)
            entries.append((s, encode_png_rgba(s, s, ds)))

    write_ico(OUT_ICO, entries)
    print(f"Generated {OUT_PNG} ({os.path.getsize(OUT_PNG)} bytes) and {OUT_ICO} ({os.path.getsize(OUT_ICO)} bytes)")


if __name__ == "__main__":
    main()
