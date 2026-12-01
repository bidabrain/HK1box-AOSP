#!/usr/bin/env python3
"""Generate android/hk1box/ir/hk1_ir.keymap from the stock SlimBOX DTB dump (custom_maps)."""
import re, sys, pathlib
repo = pathlib.Path(__file__).resolve().parent.parent
s = (repo / "info/dtb/aml_dtb.dts").read_text(encoding="utf-8", errors="replace")
out = ["# HK1 IR keymap from the stock SlimBOX DTB (custom_maps): <nec_custom> <command> <linux_keycode>",
       "# nec_custom = (~address << 8) | address, as Amlogic reports it (0xfe01 = NEC address 0x01)."]
for m in re.finditer(r'map_\d+ \{(.*?)\};', s, re.S):
    body = m.group(1)
    name = re.search(r'mapname = "([^"]+)"', body).group(1)
    cc = int(re.search(r'customcode = <(0x[0-9a-f]+)>', body).group(1), 16)
    out.append(f"# {name}")
    for e in re.search(r'keymap = <([^>]*)>', body).group(1).split():
        v = int(e, 16)
        out.append(f"0x{cc:04x} 0x{v >> 16:02x} {v & 0xffff}")
dst = repo / "android/hk1box/ir/hk1_ir.keymap"
dst.parent.mkdir(parents=True, exist_ok=True)
dst.write_text("\n".join(out) + "\n", newline="\n")
print(dst, sum(1 for l in out if l.startswith("0x")), "keys")
