#!/usr/bin/env python3
"""Rebuild an Amlogic USB Burning Tool v2 image, replacing selected items.

usage: aml_repack.py <orig.img> <out.img> [name=replacement_file ...]
  name is "<sub>.<main>" as printed by aml_unpack.py, e.g. system.PARTITION=system.simg
  The matching "<sub>.VERIFY" item is regenerated ("sha1sum <hex>") for every replaced PARTITION.
  Replacement PARTITION files keep the original file type (254 = sparse, 0 = raw), so pass a
  sparse image for items that were sparse.
"""
import hashlib
import struct
import sys
import zlib

HDR = struct.Struct("<IIIQII36s")
ITEM = struct.Struct("<IIQQQ256s256sIHH24s")
MAGIC = 0x27B51956


def cstr(b):
    return b.split(b"\0")[0].decode()


def sha1_file(path):
    h = hashlib.sha1()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 24), b""):
            h.update(chunk)
    return h.hexdigest()


def main(orig, out, repl_args):
    repl = dict(a.split("=", 1) for a in repl_args)
    with open(orig, "rb") as f:
        crc, ver, magic, size, align, n, reserve = HDR.unpack(f.read(HDR.size))
        assert magic == MAGIC and ver == 2
        items = [list(ITEM.unpack(f.read(ITEM.size))) for _ in range(n)]

    names = [f"{cstr(it[6])}.{cstr(it[5])}" for it in items]
    for k in repl:
        if k not in names:
            sys.exit(f"no item named {k}")

    # payload source per item: ("orig", offset, size) | ("file", path) | ("bytes", data)
    src = {}
    for idx, (it, name) in enumerate(zip(items, names)):
        if it[8]:  # backup item: shares data with another item
            continue
        if name in repl:
            src[idx] = ("file", repl[name])
        else:
            src[idx] = ("orig", it[3], it[4])
    for idx, name in enumerate(names):
        if name.endswith(".PARTITION") and name in repl:
            vname = name.replace(".PARTITION", ".VERIFY")
            vidx = names.index(vname)
            data = ("sha1sum " + sha1_file(repl[name])).encode()
            src[vidx] = ("bytes", data)
            print(f"{vname}: {data.decode()}")

    def size_of(s):
        if s[0] == "orig":
            return s[2]
        if s[0] == "bytes":
            return len(s[1])
        with open(s[1], "rb") as fh:
            return fh.seek(0, 2)

    # lay out payloads in original item order
    off = HDR.size + ITEM.size * n
    id_to_idx = {it[0]: i for i, it in enumerate(items)}
    for idx, it in enumerate(items):
        if idx not in src:
            continue
        # Amlogic's packer aligns every item except VERIFY items, which follow their partition directly
        if cstr(it[5]) != "VERIFY":
            off = (off + align - 1) // align * align
        sz = size_of(src[idx])
        it[3], it[4] = off, sz
        off += sz
    for idx, it in enumerate(items):
        if it[8]:
            base = items[id_to_idx[it[9]]]
            it[3], it[4] = base[3], base[4]
    total = off

    with open(orig, "rb") as fin, open(out, "w+b") as o:
        o.write(HDR.pack(0, ver, MAGIC, total, align, n, reserve))
        for it in items:
            o.write(ITEM.pack(*it))
        for idx, it in enumerate(items):
            if idx not in src:
                continue
            o.seek(it[3])
            s = src[idx]
            if s[0] == "bytes":
                o.write(s[1])
            else:
                fh = fin if s[0] == "orig" else open(s[1], "rb")
                if s[0] == "orig":
                    fh.seek(s[1])
                left = it[4]
                while left:
                    b = fh.read(min(left, 1 << 24))
                    o.write(b)
                    left -= len(b)
                if fh is not fin:
                    fh.close()
        o.truncate(total)
        # header crc: crc32 over everything after the crc field, without final xor
        o.seek(4)
        c = 0
        for chunk in iter(lambda: o.read(1 << 24), b""):
            c = zlib.crc32(chunk, c)
        o.seek(0)
        o.write(struct.pack("<I", c ^ 0xFFFFFFFF))
    print(f"{out}: {total} bytes, crc={c ^ 0xFFFFFFFF:#010x}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
