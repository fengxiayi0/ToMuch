#!/usr/bin/env python3
"""Suppress known-benign Flutter OHOS engine ERROR diagnostics.

The engine logs at ERROR for normal BufferQueue races and teardown states
(notably ohos_external_texture.cpp:488/268/453), for images without an
orientation tag, and for a one-nanosecond frame-time clamp. These flood hilog
on the texture feed and do not indicate a playback failure. There is no runtime
flag to lower their severity, so this replaces each FML_LOG(ERROR) setup with a
branch to the post-log path. Playback logic is unchanged.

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
    # ohos_external_texture.cpp:453 (buffer release failure log)
    (0x4EBA50, bytes.fromhex("685900d0"), bytes.fromhex("16000014")),
    # ohos_image_generator.cpp:411 (images without an orientation tag)
    (0x5082A4, bytes.fromhex("885800b0"), bytes.fromhex("16000014")),
    # platform_configuration.cc:478 (frame time clamp)
    (0xCD6804, bytes.fromhex("cc040054"), bytes.fromhex("26000014")),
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
