#!/usr/bin/env python3
"""
Pure-Python Android APK asset injector, zipaligner, and APK Signature Scheme
v1 (JAR) + v2 (APK Sig Block 42) signer using cryptography.

Requires ZERO Android SDK, ZERO JDK, ZERO apksigner, ZERO zipalign!
"""

from __future__ import annotations

import base64
import datetime
import hashlib
import os
import struct
import time
import zipfile
import zlib
from pathlib import Path
from typing import Callable, Dict, List, Optional, Tuple

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.hazmat.primitives.serialization import pkcs7
from cryptography.x509.oid import NameOID

CHUNK_SIZE = 1048576  # 1 MiB (APK Signature Scheme v2)
APK_SIG_BLOCK_MAGIC = b"APK Sig Block 42"
APK_SIG_V2_BLOCK_ID = 0x7109871A
VERITY_PADDING_BLOCK_ID = 0x42726577
ALGO_RSA_PKCS1_V1_5_WITH_SHA256 = 0x0103


# ---------------------------------------------------------------------------
# Persistent local signing key (%LOCALAPPDATA%\PlaymanRemakeBuilder)
# ---------------------------------------------------------------------------

def default_key_dir() -> Path:
    if os.name == "nt":
        base = os.environ.get("LOCALAPPDATA") or str(Path.home())
        return Path(base) / "PlaymanRemakeBuilder"
    return Path.home() / ".config" / "PlaymanRemakeBuilder"


def get_or_create_android_key(
    key_dir: Optional[Path] = None,
    log_cb: Callable[[str], None] = print,
) -> Tuple[rsa.RSAPrivateKey, x509.Certificate]:
    kdir = key_dir or default_key_dir()
    kdir.mkdir(parents=True, exist_ok=True)
    key_path = kdir / "android_key.pem"
    cert_path = kdir / "android_cert.pem"

    if key_path.is_file() and cert_path.is_file():
        priv = serialization.load_pem_private_key(key_path.read_bytes(), password=None)
        cert = x509.load_pem_x509_certificate(cert_path.read_bytes())
        if isinstance(priv, rsa.RSAPrivateKey):
            return priv, cert

    log_cb(f"[android] Generating local APK signing certificate in {kdir}...")
    priv = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    subject = issuer = x509.Name([
        x509.NameAttribute(NameOID.COMMON_NAME, "Playman Extreme Running Remake"),
        x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Community Build"),
        x509.NameAttribute(NameOID.COUNTRY_NAME, "US"),
    ])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(priv.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - datetime.timedelta(days=1))
        .not_valid_after(now + datetime.timedelta(days=365 * 25))
        .sign(priv, hashes.SHA256())
    )
    key_path.write_bytes(
        priv.private_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PrivateFormat.PKCS8,
            encryption_algorithm=serialization.NoEncryption(),
        )
    )
    cert_path.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    return priv, cert


# ---------------------------------------------------------------------------
# v1 JAR signature (MANIFEST.MF, PLAYMAN.SF, PLAYMAN.RSA)
# ---------------------------------------------------------------------------

def _wrap_mf_line(line: str) -> bytes:
    """Wrap a manifest header line to <=72 UTF-8 bytes per JAR specification."""
    raw = line.encode("utf-8")
    if len(raw) <= 72:
        return raw + b"\r\n"
    out = bytearray()
    pos = 0
    limit = 72
    while pos < len(raw):
        end = min(len(raw), pos + limit)
        # Don't split a multi-byte UTF-8 sequence
        while end < len(raw) and (raw[end] & 0xC0) == 0x80:
            end -= 1
        if pos > 0:
            out.extend(b" ")
        out.extend(raw[pos:end])
        out.extend(b"\r\n")
        pos = end
        limit = 71
    return bytes(out)


def _is_sig_meta_entry(name: str) -> bool:
    u = name.upper()
    if u == "META-INF/MANIFEST.MF":
        return True
    if u.startswith("META-INF/") and u.endswith((".SF", ".RSA", ".DSA", ".EC")):
        return True
    return False


def _build_v1_signature(
    entries: List[Tuple[str, bytes, int]],
    priv: rsa.RSAPrivateKey,
    cert: x509.Certificate,
) -> Tuple[bytes, bytes, bytes]:
    manifest = bytearray()
    manifest.extend(b"Manifest-Version: 1.0\r\n")
    manifest.extend(b"Created-By: Playman Remake Builder\r\n")
    manifest.extend(b"\r\n")

    sections: List[Tuple[str, bytes]] = []
    for name, data, _ctype in entries:
        digest_b64 = base64.b64encode(hashlib.sha256(data).digest()).decode("ascii")
        sec = _wrap_mf_line(f"Name: {name}") + _wrap_mf_line(f"SHA-256-Digest: {digest_b64}") + b"\r\n"
        manifest.extend(sec)
        sections.append((name, sec))

    manifest_bytes = bytes(manifest)
    mf_digest_b64 = base64.b64encode(hashlib.sha256(manifest_bytes).digest()).decode("ascii")

    sf = bytearray()
    sf.extend(b"Signature-Version: 1.0\r\n")
    sf.extend(b"Created-By: Playman Remake Builder\r\n")
    sf.extend(_wrap_mf_line(f"SHA-256-Digest-Manifest: {mf_digest_b64}"))
    sf.extend(b"X-Android-APK-Signed: 2\r\n")
    sf.extend(b"\r\n")
    for name, sec in sections:
        sec_digest_b64 = base64.b64encode(hashlib.sha256(sec).digest()).decode("ascii")
        sf.extend(_wrap_mf_line(f"Name: {name}"))
        sf.extend(_wrap_mf_line(f"SHA-256-Digest: {sec_digest_b64}"))
        sf.extend(b"\r\n")
    sf_bytes = bytes(sf)

    rsa_der = (
        pkcs7.PKCS7SignatureBuilder()
        .set_data(sf_bytes)
        .add_signer(cert, priv, hashes.SHA256())
        .sign(
            serialization.Encoding.DER,
            [pkcs7.PKCS7Options.DetachedSignature, pkcs7.PKCS7Options.Binary],
        )
    )
    return manifest_bytes, sf_bytes, rsa_der


# ---------------------------------------------------------------------------
# Zipaligned ZIP32 writer (exact 4-byte / 4096-byte alignment for stored files)
# ---------------------------------------------------------------------------

def _write_zipaligned(entries: List[Tuple[str, bytes, int]]) -> bytes:
    buf = bytearray()
    cd = bytearray()
    # Fixed DOS timestamp (2026-01-01 00:00:00) for determinism
    dos_time = 0
    dos_date = ((2026 - 1980) << 9) | (1 << 5) | 1

    for name, data, ctype in entries:
        name_b = name.encode("utf-8")
        crc = zlib.crc32(data) & 0xFFFFFFFF
        uncomp_size = len(data)
        if ctype == zipfile.ZIP_DEFLATED:
            comp_obj = zlib.compressobj(level=6, wbits=-15)
            payload = comp_obj.compress(data) + comp_obj.flush()
            method = zipfile.ZIP_DEFLATED
            extra = b""
        else:
            payload = data
            method = zipfile.ZIP_STORED
            align = 4096 if name.endswith(".so") else 4
            lfh_end = len(buf) + 30 + len(name_b)
            rem = lfh_end % align
            pad = 0 if rem == 0 else (align - rem)
            extra = b"\x00" * pad

        comp_size = len(payload)
        lfh_offset = len(buf)

        # Local File Header
        buf.extend(
            struct.pack(
                "<4sHHHHHIIIHH",
                b"PK\x03\x04",
                20,          # version needed
                0x0800,      # UTF-8 flag
                method,
                dos_time,
                dos_date,
                crc,
                comp_size,
                uncomp_size,
                len(name_b),
                len(extra),
            )
        )
        buf.extend(name_b)
        buf.extend(extra)
        buf.extend(payload)

        # Central Directory Header
        cd.extend(
            struct.pack(
                "<4sHHHHHHIIIHHHHHII",
                b"PK\x01\x02",
                20,          # version made by
                20,          # version needed
                0x0800,      # UTF-8 flag
                method,
                dos_time,
                dos_date,
                crc,
                comp_size,
                uncomp_size,
                len(name_b),
                0,           # extra len in CD
                0,           # comment len
                0,           # disk start
                0,           # internal attrs
                0,           # external attrs
                lfh_offset,
            )
        )
        cd.extend(name_b)

    cd_offset = len(buf)
    cd_size = len(cd)
    buf.extend(cd)

    count = len(entries)
    buf.extend(
        struct.pack(
            "<4sHHHHIIH",
            b"PK\x05\x06",
            0,
            0,
            count,
            count,
            cd_size,
            cd_offset,
            0,
        )
    )
    return bytes(buf)


# ---------------------------------------------------------------------------
# APK Signature Scheme v2 signer (Android 7.0 - Android 17+)
# ---------------------------------------------------------------------------

def _lp(data: bytes) -> bytes:
    return struct.pack("<I", len(data)) + data


def _find_eocd(data: bytes) -> int:
    search_start = max(0, len(data) - 65557)
    idx = data.rfind(b"PK\x05\x06", search_start)
    if idx < 0:
        raise ValueError("ZIP End of Central Directory (EOCD) not found")
    return idx


def _compute_v2_digest(section1: bytes, section2: bytes, section3: bytes) -> bytes:
    chunk_digests: List[bytes] = []
    for sec in (section1, section2, section3):
        pos = 0
        slen = len(sec)
        while pos < slen:
            chunk = sec[pos : pos + CHUNK_SIZE]
            h = hashlib.sha256()
            h.update(b"\xa5")
            h.update(struct.pack("<I", len(chunk)))
            h.update(chunk)
            chunk_digests.append(h.digest())
            pos += len(chunk)

    top = hashlib.sha256()
    top.update(b"\x5a")
    top.update(struct.pack("<I", len(chunk_digests)))
    for d in chunk_digests:
        top.update(d)
    return top.digest()


def sign_apk_v2(zip_bytes: bytes, priv: rsa.RSAPrivateKey, cert: x509.Certificate) -> bytes:
    eocd_off = _find_eocd(zip_bytes)
    cd_size, cd_offset = struct.unpack_from("<II", zip_bytes, eocd_off + 12)

    section1 = zip_bytes[:cd_offset]
    section2 = zip_bytes[cd_offset:eocd_off]
    # Per APK Signature Scheme v2 spec: EOCD CD-offset must equal the start of APK Signing Block (cd_offset)
    section3_eocd = bytearray(zip_bytes[eocd_off:])
    struct.pack_into("<I", section3_eocd, 16, cd_offset)

    root_digest = _compute_v2_digest(section1, section2, bytes(section3_eocd))

    cert_der = cert.public_bytes(serialization.Encoding.DER)
    spki_der = priv.public_key().public_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    )

    digest_entry = struct.pack("<I", ALGO_RSA_PKCS1_V1_5_WITH_SHA256) + _lp(root_digest)
    digests_seq = _lp(digest_entry)
    certs_seq = _lp(cert_der)
    attrs_seq = b""
    signed_data = _lp(digests_seq) + _lp(certs_seq) + _lp(attrs_seq)

    sig_bytes = priv.sign(signed_data, padding.PKCS1v15(), hashes.SHA256())
    sig_entry = struct.pack("<I", ALGO_RSA_PKCS1_V1_5_WITH_SHA256) + _lp(sig_bytes)
    signatures_seq = _lp(sig_entry)

    signer = _lp(signed_data) + _lp(signatures_seq) + _lp(spki_der)
    v2_value = _lp(_lp(signer))

    # Build APK Signing Block ID-value pairs
    pairs = bytearray()
    pairs.extend(struct.pack("<QI", 4 + len(v2_value), APK_SIG_V2_BLOCK_ID))
    pairs.extend(v2_value)

    # Pad total signing block size to a multiple of 4096 bytes for clean alignment
    raw_total = 8 + len(pairs) + 8 + 16
    rem = raw_total % 4096
    if rem != 0:
        pad_needed = 4096 - rem
        if pad_needed < 12:
            pad_needed += 4096
        pad_val_len = pad_needed - 12
        pairs.extend(struct.pack("<QI", 4 + pad_val_len, VERITY_PADDING_BLOCK_ID))
        pairs.extend(b"\x00" * pad_val_len)

    size_of_block = len(pairs) + 8 + 16  # excludes first uint64 size field
    signing_block = (
        struct.pack("<Q", size_of_block)
        + bytes(pairs)
        + struct.pack("<Q", size_of_block)
        + APK_SIG_BLOCK_MAGIC
    )

    new_cd_offset = cd_offset + len(signing_block)
    out_eocd = bytearray(zip_bytes[eocd_off:])
    struct.pack_into("<I", out_eocd, 16, new_cd_offset)

    return section1 + signing_block + section2 + bytes(out_eocd)


# ---------------------------------------------------------------------------
# Public entrypoint
# ---------------------------------------------------------------------------

def build_android_apk(
    shell_apk_path: Path,
    extra_assets: Dict[str, bytes],
    out_apk: Path,
    key_dir: Optional[Path] = None,
    log_cb: Callable[[str], None] = print,
    icon_webps: Optional[Dict[str, bytes]] = None,
) -> Path:
    out_apk.parent.mkdir(parents=True, exist_ok=True)
    out_apk.parent.mkdir(parents=True, exist_ok=True)
    tmp_apk = out_apk.with_name(out_apk.name + ".tmp")

    priv, cert = get_or_create_android_key(key_dir=key_dir, log_cb=log_cb)

    log_cb(f"[android] Injecting {len(extra_assets)} extracted assets into Android shell APK...")
    entries_map: Dict[str, Tuple[bytes, int]] = {}
    with zipfile.ZipFile(shell_apk_path, "r") as zin:
        for info in zin.infolist():
            if info.is_dir() or _is_sig_meta_entry(info.filename):
                continue
            entries_map[info.filename] = (zin.read(info.filename), info.compress_type)

    for rel_path, data in extra_assets.items():
        clean = rel_path.replace("\\", "/").lstrip("/")
        # In Godot Android APKs, res:// maps to APK's top-level assets/ folder,
        # so res://assets/... must be stored at assets/assets/...
        apk_path = f"assets/{clean}"
        lower = apk_path.lower()
        # Keep PNGs & OGGs stored uncompressed for fast mmap/streaming; deflate JSONs
        ctype = zipfile.ZIP_STORED if lower.endswith((".png", ".ogg")) else zipfile.ZIP_DEFLATED
        entries_map[apk_path] = (data, ctype)

    if icon_webps:
        patched_icons = 0
        for icon_path, webp_bytes in icon_webps.items():
            clean_icon = icon_path.replace("\\", "/").lstrip("/")
            if clean_icon in entries_map:
                entries_map[clean_icon] = (webp_bytes, zipfile.ZIP_STORED)
                patched_icons += 1
        if patched_icons > 0:
            log_cb(f"[android] Patched {patched_icons} Android launcher & splash icons (Playman head).")

    base_entries = [(k, entries_map[k][0], entries_map[k][1]) for k in sorted(entries_map.keys())]

    log_cb("[android] Computing v1 JAR signature (MANIFEST.MF / PLAYMAN.SF / PLAYMAN.RSA)...")
    mf_bytes, sf_bytes, rsa_der = _build_v1_signature(base_entries, priv, cert)

    all_entries = [
        ("META-INF/MANIFEST.MF", mf_bytes, zipfile.ZIP_DEFLATED),
        ("META-INF/PLAYMAN.SF", sf_bytes, zipfile.ZIP_DEFLATED),
        ("META-INF/PLAYMAN.RSA", rsa_der, zipfile.ZIP_DEFLATED),
    ] + base_entries

    log_cb("[android] Zipaligning APK...")
    aligned_zip = _write_zipaligned(all_entries)

    log_cb("[android] Applying APK Signature Scheme v2...")
    signed_apk = sign_apk_v2(aligned_zip, priv, cert)
    tmp_apk.write_bytes(signed_apk)
    for attempt in range(16):
        try:
            os.replace(tmp_apk, out_apk)
            break
        except PermissionError:
            if attempt + 1 >= 16:
                try:
                    if tmp_apk.exists():
                        tmp_apk.unlink()
                except OSError:
                    pass
                raise
            time.sleep(0.25)

    log_cb(f"[android] Built {out_apk} ({out_apk.stat().st_size:,} bytes)")
    return out_apk
