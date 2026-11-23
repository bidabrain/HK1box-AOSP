#!/usr/bin/env python3
"""Convert a raw image to an Android sparse image.

usage: img2simg.py <raw> <out.simg> [--zero=fill|skip]
  --zero=fill (default): all-zero blocks become FILL(0) chunks, so the flasher writes zeros
  --zero=skip          : all-zero blocks become DONT_CARE chunks (left untouched on the target)
usage: img2simg.py --stats <sparse>   print chunk statistics of an existing sparse image
usage: img2simg.py --like <ref.simg> <raw> <out.simg>   reuse the chunk layout of ref.simg
"""
import struct
import sys

BLK = 4096
HDR = struct.Struct("<IHHHHIIII")
CHUNK = struct.Struct("<HHII")
RAW, FILL, DONT_CARE = 0xCAC1, 0xCAC2, 0xCAC3
ZERO = bytes(BLK)
MAX_RAW_BLOCKS = 4096  # 16 MiB per raw chunk


def stats(path):
    with open(path, "rb") as f:
        magic, _a, _b, hsz, csz, blk, nblk, nchunk, _c = HDR.unpack(f.read(HDR.size))
        f.seek(hsz)
        acc = {}
        for _ in range(nchunk):
            t, _r, cb, total = CHUNK.unpack(f.read(CHUNK.size))
            f.seek(total - CHUNK.size, 1)
            n, b = acc.get(t, (0, 0))
            acc[t] = (n + 1, b + cb)
        names = {RAW: "RAW", FILL: "FILL", DONT_CARE: "DONT_CARE", 0xCAC4: "CRC"}
        print(f"blk={blk} blocks={nblk} chunks={nchunk}")
        for t, (n, b) in acc.items():
            print(f"  {names.get(t, hex(t))}: {n} chunks, {b} blocks")


def convert(src, dst, zero_mode):
    chunks = []  # (type, nblocks, payload_offset_in_src or None)
    with open(src, "rb") as f:
        size = f.seek(0, 2)
        if size % BLK:
            sys.exit("raw size is not a multiple of 4096")
        nblk = size // BLK
        f.seek(0)
        cur_type, cur_start, cur_n = None, 0, 0
        for i in range(nblk):
            b = f.read(BLK)
            t = (FILL if zero_mode == "fill" else DONT_CARE) if b == ZERO else RAW
            if t == cur_type and not (t == RAW and cur_n >= MAX_RAW_BLOCKS):
                cur_n += 1
            else:
                if cur_type is not None:
                    chunks.append((cur_type, cur_start, cur_n))
                cur_type, cur_start, cur_n = t, i, 1
        chunks.append((cur_type, cur_start, cur_n))

        with open(dst, "wb") as o:
            o.write(HDR.pack(0xED26FF3A, 1, 0, HDR.size, CHUNK.size, BLK, nblk, len(chunks), 0))
            for t, start, n in chunks:
                if t == RAW:
                    o.write(CHUNK.pack(RAW, 0, n, CHUNK.size + n * BLK))
                    f.seek(start * BLK)
                    o.write(f.read(n * BLK))
                elif t == FILL:
                    o.write(CHUNK.pack(FILL, 0, n, CHUNK.size + 4))
                    o.write(b"\0\0\0\0")
                else:
                    o.write(CHUNK.pack(DONT_CARE, 0, n, CHUNK.size))
    print(f"{dst}: {nblk} blocks, {len(chunks)} chunks")


def convert_like(src, dst, like):
    """Reuse the chunk layout of an existing sparse image: its RAW ranges stay RAW (zeros included),
    its DONT_CARE ranges stay DONT_CARE except blocks that now hold non-zero data."""
    with open(like, "rb") as f:
        magic, _a, _b, hsz, csz, blk, nblk, nchunk, _c = HDR.unpack(f.read(HDR.size))
        assert magic == 0xED26FF3A and blk == BLK
        f.seek(hsz)
        layout, pos = [], 0
        for _ in range(nchunk):
            t, _r, cb, total = CHUNK.unpack(f.read(CHUNK.size))
            f.seek(total - CHUNK.size, 1)
            if t != 0xCAC4:
                layout.append((t, pos, cb))
                pos += cb
    chunks = []
    with open(src, "rb") as f:
        if f.seek(0, 2) != nblk * BLK:
            sys.exit("raw size differs from the reference sparse image")
        for t, start, n in layout:
            if t != DONT_CARE:
                chunks.append((RAW if t == RAW else t, start, n))
                continue
            f.seek(start * BLK)
            run_t, run_s, run_n = None, start, 0
            for i in range(start, start + n):
                bt = DONT_CARE if f.read(BLK) == ZERO else RAW
                if bt == run_t:
                    run_n += 1
                else:
                    if run_t is not None:
                        chunks.append((run_t, run_s, run_n))
                    run_t, run_s, run_n = bt, i, 1
            chunks.append((run_t, run_s, run_n))
        new_raw = sum(n for t, s, n in chunks if t == RAW) - sum(n for t, s, n in layout if t == RAW)
        with open(dst, "wb") as o:
            o.write(HDR.pack(0xED26FF3A, 1, 0, HDR.size, CHUNK.size, BLK, nblk, len(chunks), 0))
            for t, start, n in chunks:
                if t == RAW:
                    o.write(CHUNK.pack(RAW, 0, n, CHUNK.size + n * BLK))
                    f.seek(start * BLK)
                    left = n * BLK
                    while left:
                        b = f.read(min(left, 1 << 24))
                        o.write(b)
                        left -= len(b)
                else:
                    o.write(CHUNK.pack(DONT_CARE, 0, n, CHUNK.size))
    print(f"{dst}: {nblk} blocks, {len(chunks)} chunks, {new_raw} blocks newly written outside the reference RAW ranges")


if __name__ == "__main__":
    if sys.argv[1] == "--stats":
        stats(sys.argv[2])
    elif sys.argv[1] == "--like":
        convert_like(sys.argv[3], sys.argv[4], sys.argv[2])
    else:
        mode = "fill"
        for a in sys.argv[3:]:
            if a.startswith("--zero="):
                mode = a.split("=", 1)[1]
        convert(sys.argv[1], sys.argv[2], mode)
