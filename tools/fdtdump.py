#!/usr/bin/env python3
"""Minimal flattened-device-tree to DTS-like text dumper (no dtc needed).

usage: fdtdump.py <file.dtb> [offset]
"""
import struct
import sys


def printable(v):
    if not v:
        return None
    if v[-1] != 0:
        return None
    parts = v[:-1].split(b"\0")
    if all(p and all(32 <= c < 127 for c in p) for p in parts):
        return ", ".join('"%s"' % p.decode() for p in parts)
    return None


def fmt(v):
    s = printable(v)
    if s is not None:
        return s
    if len(v) % 4 == 0:
        return "<" + " ".join("0x%x" % x for x in struct.unpack(">%dI" % (len(v) // 4), v)) + ">"
    return "[" + " ".join("%02x" % c for c in v) + "]"


def dump(b, base=0, out=sys.stdout):
    magic, total, off_struct, off_str = struct.unpack_from(">IIII", b, base)
    assert magic == 0xD00DFEED, hex(magic)
    p = base + off_struct
    strs = base + off_str
    depth = 0
    while True:
        tok, = struct.unpack_from(">I", b, p)
        p += 4
        if tok == 1:
            end = b.index(b"\0", p)
            name = b[p:end].decode() or "/"
            p = (end + 4) & ~3
            out.write("\t" * depth + name + " {\n")
            depth += 1
        elif tok == 2:
            depth -= 1
            out.write("\t" * depth + "};\n")
        elif tok == 3:
            ln, nameoff = struct.unpack_from(">II", b, p)
            p += 8
            v = b[p:p + ln]
            p = (p + ln + 3) & ~3
            pname = b[strs + nameoff:b.index(b"\0", strs + nameoff)].decode()
            out.write("\t" * depth + (f"{pname} = {fmt(v)};" if ln else f"{pname};") + "\n")
        elif tok == 4:
            continue
        elif tok == 9:
            break
        else:
            raise ValueError(f"bad token {tok} at {p - 4:#x}")


if __name__ == "__main__":
    data = open(sys.argv[1], "rb").read()
    dump(data, int(sys.argv[2], 0) if len(sys.argv) > 2 else 0)
