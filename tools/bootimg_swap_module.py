#!/usr/bin/env python3
"""Replace kernel modules inside an Android boot image's (gzip, newc cpio) ramdisk.

usage (in WSL, from the AOSP tree's host tools):
  bootimg_swap_module.py <in boot.img> <out boot.img> <module.ko> [<module.ko> ...]
Each module replaces the ramdisk entry with the same file name (e.g. lib/modules/meson-drm.ko).
Everything else (kernel, dtb, cmdline, header) is kept, via unpack_bootimg / mkbootimg.
"""
import gzip
import os
import shlex
import subprocess
import sys
import tempfile

AOSP = os.environ.get("AOSP_SRC", os.path.expanduser("~/android/aosp-yukawa"))
HOST = f"{AOSP}/out/host/linux-x86/bin"


def cpio_entries(data):
    off = 0
    while True:
        hdr = data[off:off + 110]
        assert hdr[:6] in (b"070701", b"070702"), f"bad cpio magic at {off}"
        f = [int(hdr[6 + i * 8:14 + i * 8], 16) for i in range(13)]
        namesize, filesize = f[11], f[6]
        name = data[off + 110:off + 110 + namesize - 1].decode()
        nend = (off + 110 + namesize + 3) & ~3
        dend = (nend + filesize + 3) & ~3
        yield hdr, name, data[nend:nend + filesize]
        off = dend
        if name == "TRAILER!!!":
            return


def cpio_build(entries):
    out = bytearray()
    for hdr, name, body in entries:
        fields = bytearray(hdr)
        fields[6 + 6 * 8:14 + 6 * 8] = b"%08x" % len(body)   # c_filesize
        fields[6 + 11 * 8:14 + 11 * 8] = b"%08x" % (len(name.encode()) + 1)
        out += fields + name.encode() + b"\0"
        out += b"\0" * (-len(out) % 4)
        out += body
        out += b"\0" * (-len(out) % 4)
    return bytes(out)


def main(src, dst, modules):
    with tempfile.TemporaryDirectory() as tmp:
        args = subprocess.run([f"{HOST}/unpack_bootimg", "--boot_img", src, "--out", tmp,
                               "--format=mkbootimg"], check=True, capture_output=True,
                              text=True).stdout
        rd = open(f"{tmp}/ramdisk", "rb").read()
        cpio = gzip.decompress(rd)
        repl = {os.path.basename(m): open(m, "rb").read() for m in modules}
        done = set()
        entries = []
        for hdr, name, body in cpio_entries(cpio):
            base = os.path.basename(name)
            if base in repl and name.endswith(".ko"):
                print(f"replace {name}: {len(body)} -> {len(repl[base])} bytes")
                body = repl[base]
                done.add(base)
            entries.append((hdr, name, body))
        missing = set(repl) - done
        assert not missing, f"not in ramdisk: {missing}"
        open(f"{tmp}/ramdisk", "wb").write(gzip.compress(cpio_build(entries), 9))
        cmd = [f"{HOST}/mkbootimg"] + shlex.split(args) + ["--output", dst]
        subprocess.run(cmd, check=True)
    print("wrote", dst)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
