#!/usr/bin/env python3
"""Writes prebuilt/reset_settings.uf2: fills the settings sector (last 4 KB of
the Pico W's 2 MB flash) with 0xFF so the firmware boots with defaults
(USB serial mode, Warthog identity). Firmware itself is not touched."""
import struct, sys
FLASH_BASE, FLASH_SIZE, SECTOR = 0x10000000, 2 * 1024 * 1024, 4096
FAMILY_RP2040 = 0xE48BFF56
addr0 = FLASH_BASE + FLASH_SIZE - SECTOR
blocks = SECTOR // 256
out = bytearray()
for i in range(blocks):
    hdr = struct.pack("<IIIIIIII", 0x0A324655, 0x9E5D5157, 0x00002000, addr0 + i * 256, 256, i, blocks, FAMILY_RP2040)
    data = b"\xff" * 256 + b"\x00" * (476 - 256)
    out += hdr + data + struct.pack("<I", 0x0AB16F30)
path = sys.argv[1] if len(sys.argv) > 1 else "prebuilt/reset_settings.uf2"
open(path, "wb").write(out)
print(f"wrote {path} ({len(out)} bytes)")
