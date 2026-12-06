#!/usr/bin/env bash
# Idempotently patch Amlogic/SlimBOX libwifi-hal-common-ext.so SDIO ID "8179" -> "9082"
# so SmartChip S9082C (SDIO 02E7:9082) loads /vendor/lib/modules/8189es.ko with
# ifname=wlan0 if2name=p2p0. Leaves all ELF offsets and .data.rel.ro pointers intact.
set -euo pipefail

usage() {
    cat <<EOF
Usage: $0 <input_libwifi-hal-common-ext.so> [output_path]
  If output_path is omitted, prints verification status only (dry-run).
  Use '--in-place' as output_path to overwrite in-place while preserving inode/SELinux xattr.
EOF
    exit 1
}

[ "$#" -lt 1 ] || [ "$#" -gt 2 ] && usage

SRC="$1"
DST="${2:-}"

[ -f "$SRC" ] || { echo "Error: file not found: $SRC" >&2; exit 1; }

python3 - "$SRC" "$DST" <<'PY'
import hashlib, os, sys

src, dst = sys.argv[1], sys.argv[2]
ORIG_PAT = b"8179\x008189es\x00"
PATCHED_PAT = b"9082\x008189es\x00"
KNOWN_ORIG_SHA256 = "34f0b90145bd8e91e01c3aad11182e1cb41dd8da92a3db57fe041c9fbf53b464"
KNOWN_PATCHED_SHA256 = "130228a916111a8fffc16fe8cf1803ce8ebb087cbebe42c78972084dd5f40b25"


def find_all(buf: bytes, pat: bytes) -> list[int]:
    offs = []
    pos = 0
    while True:
        idx = buf.find(pat, pos)
        if idx < 0:
            return offs
        offs.append(idx)
        pos = idx + 1


with open(src, "rb") as f:
    raw = f.read()

if raw[:4] != b"\x7fELF":
    raise SystemExit(f"Refusing to patch: {src} is not an ELF binary.")

sha = hashlib.sha256(raw).hexdigest()
orig_hits = find_all(raw, ORIG_PAT)
patched_hits = find_all(raw, PATCHED_PAT)

if len(patched_hits) == 1 and not orig_hits:
    print(f"Already patched at 0x{patched_hits[0]:x} (SHA256={sha}).")
    if dst and dst != "--in-place" and os.path.abspath(dst) != os.path.abspath(src):
        with open(dst, "wb") as out:
            out.write(raw)
    sys.exit(0)

if len(orig_hits) != 1 or patched_hits:
    raise SystemExit(
        f"Refusing to patch: expected exactly 1 match for {ORIG_PAT!r} and 0 for "
        f"{PATCHED_PAT!r}, got {len(orig_hits)} and {len(patched_hits)} (SHA256={sha})."
    )

str_off = orig_hits[0]
data = bytearray(raw)
data[str_off:str_off + 4] = b"9082"
new_sha = hashlib.sha256(data).hexdigest()

if sha == KNOWN_ORIG_SHA256 and new_sha != KNOWN_PATCHED_SHA256:
    raise SystemExit(f"Unexpected output SHA256 {new_sha} for known SlimBOX HAL.")

if not dst:
    print(
        f"Dry-run OK: {src} verified, ready to patch 4 bytes at 0x{str_off:x} "
        f"(new SHA256={new_sha})."
    )
elif dst == "--in-place":
    # r+b write in-place preserves inode, ownership, mode, and security.selinux xattr
    with open(src, "r+b") as f:
        f.seek(str_off)
        f.write(b"9082")
    print(f"Patched in-place: {src} at 0x{str_off:x} (SHA256={new_sha}).")
else:
    with open(dst, "wb") as f:
        f.write(data)
    print(f"Wrote patched copy: {dst} (0x{str_off:x}, SHA256={new_sha}).")
PY
