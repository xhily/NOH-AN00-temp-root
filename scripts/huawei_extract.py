#!/usr/bin/env python3
"""Huawei UPDATE.APP parser: split into named partition images by CRC header."""
import os, sys, struct, zlib

MAGIC_SIZE = 0x4
HEADER_MIN = 0x28

def parse_header(buf, off):
    """Parse a Huawei update.app image header at offset.
    Returns (name, size, data_off, header_len) or None."""
    if off + HEADER_MIN > len(buf):
        return None
    crc = struct.unpack_from("<I", buf, off)[0]
    name = buf[off + 4:off + 12].rstrip(b"\x00").decode("ascii", "replace")
    size = struct.unpack_from("<I", buf, off + 20)[0]
    # sanity checks
    if not name or any(c < 32 or c > 126 for c in name.encode("ascii", "replace")):
        return None
    if size <= 0 or size > 1024 * 1024 * 1024:
        return None
    hdr_ver = struct.unpack_from("<I", buf, off + 28)[0]
    # header length: fixed part 0x28 + utf16 name(256*2) in classic format = 0x118...
    # determine by locating the 0xAA55 / name2; but easy: images are 4K aligned,
    # data starts at next 4K boundary after header.
    data_off = ((off + 0x118 + 4095) // 4096) * 4096
    return name, size, data_off, crc, hdr_ver

def scan(path):
    buf = open(path, "rb").read()
    print("file size", len(buf))
    seen = {}
    off = 0
    while off < len(buf) - HEADER_MIN:
        # scan for plausible headers: name field printable 8 bytes
        h = parse_header(buf, off)
        if h:
            name, size, data_off, crc, ver = h
            key = (name, off)
            if name not in seen:
                print("HDR @0x%x name=%-16s size=%10d (0x%x) data@0x%x ver=%d crc=%08x" %
                      (off, name, size, size, data_off, crc, ver))
                seen[name] = (off, size, data_off)
        off += 4
    return seen

def main():
    path = sys.argv[1]
    scan(path)

if __name__ == "__main__":
    main()
