#!/usr/bin/env python3
"""Pieces of the HK1 Box USB Burning Tool package (see scripts/make_hk1_burn.sh).

  hk1_burnpkg.py bootimg <uImage> <dtb> <out>
      Android boot image (header v1, like SlimBOX's) whose kernel is our u-boot wrapped as a
      legacy uImage: the stock u-boot's default "storeboot" (imgread kernel boot; bootm) then
      starts our u-boot without any change to the stock environment.

  hk1_burnpkg.py tramp <tramp.bin> <u-boot.bin> <out>
      android/hk1box/tools/uboot_tramp.S (arm64 Image header + trampoline) followed by u-boot.bin.

  hk1_burnpkg.py sparse <layout.txt> <out> part=file|zero[:bytes] ...
      One Android sparse image covering our partitions from the first one in layout.txt
      ("name start count" in sectors) to the end of the last named one. part=file writes a
      raw file or an Android sparse image (FILL chunks become RAW: the stock flasher is only
      known to handle RAW and DONT_CARE); part=zero:N writes N zero bytes. Everything else is
      DONT_CARE (left as it is, erased by a normal-erase burn).

  hk1_burnpkg.py pack <stock.img> <out.img> [-name ...] [name=file ...]
      Rebuild an Amlogic v2 burn image from a stock one: "-sub.main" drops an item,
      "sub.main=file" replaces or adds one. Every replaced/added PARTITION gets a new
      "sub.VERIFY" item ("sha1sum <hex>"); a sparse PARTITION (Android sparse magic) is typed 254.
"""
import hashlib
import struct
import sys
import zlib

BLK = 4096
SPARSE_MAGIC = 0xED26FF3A
RAW, FILL, DONT_CARE, CRC = 0xCAC1, 0xCAC2, 0xCAC3, 0xCAC4


# ---------------------------------------------------------------- boot image
def bootimg(kernel_path, dtb, out, kernel_addr="0x20080000"):
    kernel = open(kernel_path, "rb").read()
    second = open(dtb, "rb").read()
    page = 2048
    pad = lambda b: b + b"\0" * (-len(b) % page)
    sha = hashlib.sha1()
    for blob in (kernel, b"", second):          # mkbootimg's id: data and sizes
        sha.update(blob)
        sha.update(struct.pack("<I", len(blob)))
    sha.update(struct.pack("<I", 0))            # recovery dtbo size (v1)
    hdr = b"ANDROID!" + struct.pack(
        "<10I", len(kernel), int(kernel_addr, 0), 0, 0x01000000, len(second), 0x00F00000,
        0x00000100, page, 1, 0x12000128)   # os_version as in SlimBOX's boot image
    hdr += b"\0" * 16 + b"\0" * 512 + sha.digest() + b"\0" * 12 + b"\0" * 1024
    hdr += struct.pack("<IQI", 0, 0, 1648)
    assert len(hdr) == 1648
    with open(out, "wb") as o:
        o.write(pad(hdr) + pad(kernel) + pad(second))


# ---------------------------------------------------------------- trampoline + u-boot
def tramp(stub_path, uboot_path, out):
    """uboot_tramp.S binary (Linux Image header, size slot at 0x40) + u-boot.bin."""
    stub = bytearray(open(stub_path, "rb").read())
    payload = open(uboot_path, "rb").read()
    assert len(stub) % 16 == 0 and stub[0x38:0x3C] == b"ARMd" and stub[0x40:0x48] == bytes(8),         "unexpected trampoline layout"
    stub[0x40:0x48] = struct.pack("<Q", len(payload))
    assert len(stub) + len(payload) <= struct.unpack("<Q", stub[16:24])[0], "image_size too small"
    open(out, "wb").write(bytes(stub) + payload)
    print(f"{out}: {len(stub)}-byte trampoline + {len(payload)}-byte u-boot")


# ---------------------------------------------------------------- sparse image
class Sparse:
    def __init__(self):
        self.chunks = []  # (type, blocks, payload: bytes | (path, offset, length) | None)

    def raw(self, data_ref, blocks):
        self.chunks.append((RAW, blocks, data_ref))

    def skip(self, blocks):
        if blocks:
            if self.chunks and self.chunks[-1][0] == DONT_CARE:
                t, b, p = self.chunks.pop()
                blocks += b
            self.chunks.append((DONT_CARE, blocks, None))

    def write(self, out, total_blocks):
        used = sum(b for _, b, _ in self.chunks)
        assert used <= total_blocks
        self.skip(total_blocks - used)
        with open(out, "wb") as o:
            o.write(struct.pack("<IHHHHIIII", SPARSE_MAGIC, 1, 0, 28, 12, BLK,
                                total_blocks, len(self.chunks), 0))
            for t, blocks, p in self.chunks:
                if t == DONT_CARE:
                    o.write(struct.pack("<HHII", t, 0, blocks, 12))
                    continue
                o.write(struct.pack("<HHII", t, 0, blocks, 12 + blocks * BLK))
                if isinstance(p, bytes):
                    o.write(p)
                else:
                    path, off, length = p
                    with open(path, "rb") as f:
                        f.seek(off)
                        left = length
                        while left:
                            b = f.read(min(left, 1 << 24))
                            assert b, f"short read in {path}"
                            o.write(b)
                            left -= len(b)
                    o.write(b"\0" * (blocks * BLK - length))


def add_file(sp, path, part_blocks):
    """Append a raw or sparse file at the current position; return the blocks used."""
    with open(path, "rb") as f:
        head = f.read(28)
    if struct.unpack("<I", head[:4])[0] == SPARSE_MAGIC:
        _, _, _, fhs, chs, bs, tb, tc, _ = struct.unpack("<IHHHHIIII", head)
        assert bs == BLK and tb <= part_blocks, f"{path}: {tb} blocks > {part_blocks}"
        with open(path, "rb") as f:
            f.seek(fhs)
            for _ in range(tc):
                t, _, n, sz = struct.unpack("<HHII", f.read(chs))
                pos = f.tell()
                if t == RAW:
                    sp.raw((path, pos, n * BLK), n)
                elif t == FILL:
                    sp.raw(f.read(4) * (n * BLK // 4), n)
                elif t == DONT_CARE:
                    sp.skip(n)
                elif t != CRC:
                    sys.exit(f"{path}: unknown chunk {t:#x}")
                f.seek(pos + sz - chs)
        return tb
    with open(path, "rb") as f:
        size = f.seek(0, 2)
    blocks = -(-size // BLK)
    assert blocks <= part_blocks, f"{path}: {size} bytes > partition"
    sp.raw((path, 0, size), blocks)
    return blocks


def sparse(layout, out, specs):
    parts = []
    for line in open(layout):
        name, start, count = line.split()
        parts.append((name, int(start), int(count)))
    base = parts[0][1]
    want = dict(s.split("=", 1) for s in specs)
    for k in want:
        assert k in [p[0] for p in parts], f"no partition {k}"
    last = max(i for i, p in enumerate(parts) if p[0] in want)
    sp = Sparse()
    pos = 0  # blocks written from base
    for name, start, count in parts[:last + 1]:
        assert (start - base) % 8 == 0 and count % 8 == 0 or name == parts[last][0]
        sp.skip((start - base) // 8 - pos)
        pos = (start - base) // 8
        part_blocks = count // 8
        if name not in want:
            continue
        v = want[name]
        if v.startswith("zero:"):
            n = -(-int(v[5:]) // BLK)
            assert n <= part_blocks
            sp.raw(b"\0" * (n * BLK), n)
            used = n
        else:
            used = add_file(sp, v, part_blocks)
        pos += used
        if name != parts[last][0]:
            sp.skip(part_blocks - used)
            pos = (start - base) // 8 + part_blocks
    sp.write(out, pos)
    print(f"{out}: {pos} blocks ({pos * BLK / 2**20:.1f} MiB from sector {base}), "
          f"{len(sp.chunks)} chunks")


# ---------------------------------------------------------------- burn package
HDR = struct.Struct("<IIIQII36s")
ITEM = struct.Struct("<IIQQQ256s256sIHH24s")
PKG_MAGIC = 0x27B51956


def cstr(b):
    return b.split(b"\0")[0].decode()


def sha1_file(path):
    h = hashlib.sha1()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 24), b""):
            h.update(chunk)
    return h.hexdigest()


def pack(orig, out, args):
    with open(orig, "rb") as f:
        _, ver, magic, _, align, n, reserve = HDR.unpack(f.read(HDR.size))
        assert magic == PKG_MAGIC and ver == 2
        items = [list(ITEM.unpack(f.read(ITEM.size))) for _ in range(n)]
    name = lambda it: f"{cstr(it[6])}.{cstr(it[5])}"
    by_id = {it[0]: it for it in items}
    # entries: [sub, main, ftype, verify, source, backup_of_name]
    ents = []
    for it in items:
        src = None if it[8] else ("orig", it[3], it[4])
        ents.append([cstr(it[6]), cstr(it[5]), it[1], it[7], src,
                     name(by_id[it[9]]) if it[8] else None])
    find = lambda nm: next((e for e in ents if f"{e[0]}.{e[1]}" == nm), None)
    for a in args:
        if a.startswith("-"):
            e = find(a[1:])
            assert e, f"no item {a[1:]}"
            ents.remove(e)
            if e[1] == "PARTITION":
                v = find(f"{e[0]}.VERIFY")
                if v:
                    ents.remove(v)
            continue
        nm, path = a.split("=", 1)
        sub, main = nm.rsplit(".", 1)
        with open(path, "rb") as fh:
            sparse_file = struct.unpack("<I", fh.read(4))[0] == SPARSE_MAGIC
        e = find(nm)
        if not e:
            e = [sub, main, 0, 1 if main == "PARTITION" else 0, None, None]
            ents.append(e)
        e[2] = 254 if sparse_file else 0
        e[4] = ("file", path)
        if main == "PARTITION":
            data = ("sha1sum " + sha1_file(path)).encode()
            v = find(f"{sub}.VERIFY")
            if not v:
                v = [sub, "VERIFY", 0, 0, None, None]
                ents.append(v)
            v[4] = ("bytes", data)
            print(f"{sub}.VERIFY: {data.decode()}")
    for e in ents:
        assert e[5] is None or find(e[5]), f"backup target {e[5]} dropped"
    # Amlogic's packer: USB items first, then the rest by sub name (VERIFY after its PARTITION)
    order = {"USB": 0}
    ents.sort(key=lambda e: (order.get(e[1], 1), e[0] if order.get(e[1], 1) else "",
                             e[1] != "PARTITION" and e[1] != "USB"))
    usb = [e for e in ents if e[1] == "USB"]
    usb.sort(key=lambda e: e[0] != "DDR")
    ents = usb + [e for e in ents if e[1] != "USB"]

    def size_of(s):
        if s[0] == "orig":
            return s[2]
        if s[0] == "bytes":
            return len(s[1])
        with open(s[1], "rb") as fh:
            return fh.seek(0, 2)

    n = len(ents)
    off = HDR.size + ITEM.size * n
    placed = {}
    for i, e in enumerate(ents):
        if e[4] is None:
            continue
        if e[1] != "VERIFY":
            off = (off + align - 1) // align * align
        sz = size_of(e[4])
        placed[i] = (off, sz)
        off += sz
    total = off
    idx_of = {f"{e[0]}.{e[1]}": i for i, e in enumerate(ents)}
    out_items = []
    for i, e in enumerate(ents):
        if e[5]:
            j = idx_of[e[5]]
            o, sz = placed[j]
            bak, bakid = 1, j
        else:
            (o, sz), bak, bakid = placed[i], 0, 0
        out_items.append(ITEM.pack(i, e[2], 0, o, sz, e[1].encode(), e[0].encode(), e[3],
                                   bak, bakid, b"\0" * 24))
    with open(orig, "rb") as fin, open(out, "w+b") as o:
        o.write(HDR.pack(0, ver, PKG_MAGIC, total, align, n, reserve))
        for it in out_items:
            o.write(it)
        for i, e in enumerate(ents):
            if i not in placed:
                continue
            o.seek(placed[i][0])
            s = e[4]
            if s[0] == "bytes":
                o.write(s[1])
                continue
            fh = fin if s[0] == "orig" else open(s[1], "rb")
            if s[0] == "orig":
                fh.seek(s[1])
            left = placed[i][1]
            while left:
                b = fh.read(min(left, 1 << 24))
                assert b
                o.write(b)
                left -= len(b)
            if fh is not fin:
                fh.close()
        o.truncate(total)
        o.seek(4)
        c = 0
        for chunk in iter(lambda: o.read(1 << 24), b""):
            c = zlib.crc32(chunk, c)
        o.seek(0)
        o.write(struct.pack("<I", c ^ 0xFFFFFFFF))
    for i, e in enumerate(ents):
        print(f"  {i:2d} {e[0]}.{e[1]} type={e[2]}" + (f" (backup of {e[5]})" if e[5] else ""))
    print(f"{out}: {total} bytes")


if __name__ == "__main__":
    cmd, rest = sys.argv[1], sys.argv[2:]
    if cmd == "bootimg":
        bootimg(*rest)
    elif cmd == "tramp":
        tramp(*rest)
    elif cmd == "sparse":
        sparse(rest[0], rest[1], rest[2:])
    elif cmd == "pack":
        pack(rest[0], rest[1], rest[2:])
    else:
        sys.exit(__doc__)
