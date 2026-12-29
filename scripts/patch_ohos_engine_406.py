#!/usr/bin/env python3
"""Suppress the benign OHOS external-texture 40601000 ERROR log.

The Flutter OHOS engine logs an ERROR every time OH_NativeImage has no buffer
yet while a texture frame is pending (ohos_external_texture.cpp:488). It is a
normal BufferQueue race and floods hilog on the texture feed; it does not
indicate a playback failure. There is no runtime flag to lower its severity, so
this replaces the start of that one FML_LOG(ERROR) block with a branch to the
post-log path. Playback logic is unchanged.

The offsets are specific to the engine shipped with flutter 3.47.7-ohos-1.0.1.
The script verifies the original instructions and is idempotent.
"""
import sys
from pathlib import Path

PATCHES = [
    # ohos_external_texture.cpp:488 (GetConsumerNativeBuffer)
    (0x4EA45C, bytes.fromhex("685900f0"), bytes.fromhex("16000014")),
    # ohos_external_texture.cpp:268 (skip delayed frame log)
    (0x4EB6F4, bytes.fromhex("c2e6ff90"), bytes.fromhex("2a000014")),
]

def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <libflutter.so>", file=sys.stderr)
        return 2
    path = Path(sys.argv[1])
    data = bytearray(path.read_bytes())
    changed = False
    for offset, original, patched in PATCHES:
        if offset + 4 > len(data):
            print(f"ERROR: {path} too small for offset 0x{offset:x}", file=sys.stderr)
            return 1
        current = bytes(data[offset:offset + 4])
        if current == patched:
            continue
        if current != original:
            print(
                f"ERROR: unexpected bytes at 0x{offset:x}: {current.hex()} "
                f"(expected {original.hex()})",
                file=sys.stderr,
            )
            return 1
        data[offset:offset + 4] = patched
        changed = True
    if not changed:
        print(f"libflutter 406 log patches already applied: {path}")
        return 0
    path.write_bytes(data)
    print(f"patched 406 log sites in {path}")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
