#!/usr/bin/env python3
"""Suppress the benign OHOS external-texture 40601000 ERROR log.

The Flutter OHOS engine logs an ERROR every time OH_NativeImage has no buffer
yet while a texture frame is pending (ohos_external_texture.cpp:488). It is a
normal BufferQueue race and floods hilog on the texture feed; it does not
indicate a playback failure. There is no runtime flag to lower its severity, so
this replaces the start of that one FML_LOG(ERROR) block with a branch to the
post-log path. Playback logic is unchanged.

The offset is specific to the engine shipped with flutter 3.47.7-ohos-1.0.1.
The script verifies the original instructions and is idempotent.
"""
import sys
from pathlib import Path

OFFSET = 0x4EA45C
ORIGINAL = bytes.fromhex("685900f0")  # adrp x8, 0x101a000
PATCHED = bytes.fromhex("16000014")   # b 0x4eb4b4 (skip log setup)

def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <libflutter.so>", file=sys.stderr)
        return 2
    path = Path(sys.argv[1])
    data = bytearray(path.read_bytes())
    if OFFSET + 4 > len(data):
        print(f"ERROR: {path} too small for offset 0x{OFFSET:x}", file=sys.stderr)
        return 1
    current = bytes(data[OFFSET:OFFSET + 4])
    if current == PATCHED:
        print(f"libflutter 406 log patch already applied: {path}")
        return 0
    if current != ORIGINAL:
        print(
            f"ERROR: unexpected bytes at 0x{OFFSET:x}: {current.hex()} "
            f"(expected {ORIGINAL.hex()})",
            file=sys.stderr,
        )
        return 1
    data[OFFSET:OFFSET + 4] = PATCHED
    path.write_bytes(data)
    print(f"patched 406 log site in {path}")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
