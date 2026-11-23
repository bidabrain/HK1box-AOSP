#!/usr/bin/env python3
"""Unpack an Amlogic USB Burning Tool image (v2 format) into its items.

usage: aml_unpack.py <image.img> <out_dir>
"""
import os
import struct
import sys

HDR = struct.Struct("<IIIQII36s")          # crc, ver, magic, imageSz, align, itemNum, reserve
ITEM = struct.Struct("<IIQQQ256s256sIHH24s")  # v2 item info, 576 bytes
MAGIC = 0x27B51956


def main(img, out):
    os.makedirs(out, exist_ok=True)
    with open(img, "rb") as f:
        crc, ver, magic, size, align, n, _ = HDR.unpack(f.read(HDR.size))
        if magic != MAGIC or ver != 2:
            sys.exit(f"not an Amlogic v2 image (magic={magic:#x}, ver={ver})")
        print(f"version={ver} size={size} items={n} align={align}")
        items = [ITEM.unpack(f.read(ITEM.size)) for _ in range(n)]
        for (iid, ftype, _cur, off, sz, main, sub, verify, isbak, bakid, _r) in items:
            main = main.split(b"\0")[0].decode()
            sub = sub.split(b"\0")[0].decode()
            name = f"{sub}.{main}"
            print(f"{iid:2d} type={ftype} off={off:#010x} size={sz:>11} verify={verify} backup={isbak}:{bakid} {name}")
            if isbak:
                continue
            f.seek(off)
            left = sz
            with open(os.path.join(out, name), "wb") as o:
                while left:
                    chunk = f.read(min(left, 1 << 24))
                    if not chunk:
                        sys.exit(f"truncated item {name}")
                    o.write(chunk)
                    left -= len(chunk)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
