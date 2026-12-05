#!/usr/bin/env python3
"""HK1 Box boot logo: the AOSP boot animation's "android" wordmark, grey on black.

usage: aml_logo.py <android-logo-mask.png> <stock logo.PARTITION> <out-dir>
writes <out-dir>/
  uboot_logo.bmp    512x128 24-bit BMP for our u-boot's 'logo' partition (bmp display m m)
  bootup.bmp        1920x1080 RGB565 BMP, the same mark centred (the stock image format)
  logo.PARTITION    the stock Amlogic AML_RES logo image with 'bootup' replaced by bootup.bmp
                    (gzip), every other item (upgrade screens) unchanged

The AOSP boot animation draws android-logo-mask.png at its native size, centred, and lets the
shine texture show through the transparent letters; drawing the letters grey at the same size
and place makes the u-boot logo line up with the animation that follows.
"""
import gzip
import struct
import sys
import zlib

from PIL import Image

GREY = (200, 200, 200)
W, H = 1920, 1080


def wordmark(mask_png):
    m = Image.open(mask_png).convert("RGBA")
    letters = m.split()[3].point(lambda a: 255 - a)  # opaque mask, transparent letters
    fg = Image.new("RGB", m.size, GREY)
    return Image.composite(fg, Image.new("RGB", m.size, (0, 0, 0)), letters)


def bmp565(img):
    """BI_BITFIELDS RGB565 bottom-up BMP, like the stock 'bootup'."""
    w, h = img.size
    stride = (w * 2 + 3) & ~3
    px = img.load()
    rows = []
    for y in range(h - 1, -1, -1):
        row = bytearray()
        for x in range(w):
            r, g, b = px[x, y]
            row += struct.pack("<H", ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3))
        rows.append(bytes(row) + b"\0" * (stride - len(row)))
    data = b"".join(rows) + b"\0\0"  # the stock file carries 2 bytes of padding too
    # BITMAPV3INFOHEADER (56 bytes: + R/G/B/A masks), exactly like the stock 'bootup'
    off = 14 + 56
    hdr = struct.pack("<2sIHHI", b"BM", off + len(data), 0, 0, off)
    info = struct.pack("<IiiHHIIiiII", 56, w, h, 1, 16, 3, len(data), 3779, 3779, 0, 0)
    masks = struct.pack("<IIII", 0xF800, 0x07E0, 0x001F, 0)
    return hdr + info + masks + data


def res_replace(stock, name, payload):
    """Rebuild an AML_RES v2 image with one item's data replaced."""
    crc, ver, magic, size, n, align = struct.unpack_from("<II8sIII", stock, 0)
    assert magic == b"AML_RES!" and ver == 2, (magic, ver)
    items = []
    for i in range(n):
        o = 0x40 + i * 0x40
        head = list(struct.unpack_from("<8I", stock, o))
        nm = stock[o + 0x20:o + 0x40]
        data = stock[head[3]:head[3] + head[2]]
        if nm.split(b"\0")[0] == name:
            data = payload
        items.append((head, nm, data))
    assert any(nm.split(b"\0")[0] == name for _, nm, _ in items), name
    out = bytearray(0x40 + n * 0x40)
    pos = len(out)
    for i, (head, nm, data) in enumerate(items):
        pos = (pos + align - 1) // align * align
        head[2], head[3] = len(data), pos
        struct.pack_into("<8I", out, 0x40 + i * 0x40, *head)
        out[0x40 + i * 0x40 + 0x20:0x40 + i * 0x40 + 0x40] = nm
        out += b"\0" * (pos - len(out)) + data
        pos = len(out)
    struct.pack_into("<II8sIII", out, 0, 0, ver, magic, len(out), n, align)
    struct.pack_into("<I", out, 0, ~zlib.crc32(bytes(out[4:])) & 0xFFFFFFFF)
    return bytes(out)


def main(mask_png, stock_logo, outdir):
    mark = wordmark(mask_png)
    mark.save(f"{outdir}/uboot_logo.bmp")
    full = Image.new("RGB", (W, H), (0, 0, 0))
    full.paste(mark, ((W - mark.width) // 2, (H - mark.height) // 2))
    bootup = bmp565(full)
    open(f"{outdir}/bootup.bmp", "wb").write(bootup)
    full.resize((640, 360)).save(f"{outdir}/bootup_preview.png")
    stock = open(stock_logo, "rb").read()
    # check our reader/CRC against the stock image before trusting the rebuild
    assert struct.unpack_from("<I", stock, 0)[0] == ~zlib.crc32(stock[4:]) & 0xFFFFFFFF
    new = res_replace(stock, b"bootup", gzip.compress(bootup, 9, mtime=0))
    open(f"{outdir}/logo.PARTITION", "wb").write(new)
    print(f"bootup.bmp {len(bootup)} B, logo.PARTITION {len(new)} B")


if __name__ == "__main__":
    main(*sys.argv[1:4])
