#!/usr/bin/env python3
"""Convert an Android sparse image to a raw image. usage: simg2img.py <in> <out>"""
import struct
import sys

HDR = struct.Struct("<IHHHHIIII")
CHUNK = struct.Struct("<HHII")
RAW, FILL, DONT_CARE, CRC = 0xCAC1, 0xCAC2, 0xCAC3, 0xCAC4


def main(src, dst):
    with open(src, "rb") as f, open(dst, "wb") as o:
        magic, _maj, _min, hsz, csz, blk, nblk, nchunk, _crc = HDR.unpack(f.read(HDR.size))
        if magic != 0xED26FF3A:
            sys.exit("not a sparse image")
        f.seek(hsz)
        for _ in range(nchunk):
            ctype, _r, cblocks, total = CHUNK.unpack(f.read(CHUNK.size))
            f.seek(csz - CHUNK.size, 1)
            data_len = total - csz
            n = cblocks * blk
            if ctype == RAW:
                left = n
                while left:
                    b = f.read(min(left, 1 << 24))
                    o.write(b)
                    left -= len(b)
            elif ctype == FILL:
                pat = f.read(4)
                if pat == b"\0\0\0\0":
                    o.seek(n, 1)
                else:
                    o.write(pat * (n // 4))
            elif ctype == DONT_CARE:
                o.seek(n, 1)
            elif ctype == CRC:
                f.seek(data_len, 1)
            else:
                sys.exit(f"bad chunk type {ctype:#x}")
        o.truncate(blk * nblk)
    print(f"{dst}: {blk * nblk} bytes")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
