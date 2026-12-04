#!/usr/bin/env python3
"""Replace PARTS_DEFAULT in a u-boot board header with the layout in hk1_partitions.txt.

u-boot's Android bootcmd runs `gpt verify mmc ${mmcdev} ${partitions}` and drops into
fastboot if the card does not match, so the header and make_hk1_sdcard.sh must agree.
usage: hk1_uboot_parts.py <header.h> <hk1_partitions.txt>
"""
import re
import sys

BOOTABLE = {"boot_a", "boot_b", "metadata"}


def read_table(path):
    """rows of (name, size, start); start is given for the first partition only (default 1M)."""
    rows = []
    for line in open(path):
        fields = line.split("#")[0].split()
        if fields:
            rows.append((fields[0], fields[1], fields[2] if len(fields) > 2 else None))
    return rows


def main():
    header, table = sys.argv[1], sys.argv[2]
    lines = ['#define PARTS_DEFAULT \\', '\t"uuid_disk=${uuid_gpt_disk};" \\']
    rows = read_table(table)
    for i, (name, size, first) in enumerate(rows):
        start = f",start={first or '1M'}" if i == 0 else ""
        extra = ",bootable" if name in BOOTABLE else ""
        tail = " \\" if i < len(rows) - 1 else ""
        lines.append(f'\t"name={name}{start},size={size}{extra},uuid=${{uuid_gpt_{name}}};"{tail}')
    body = "\n".join(lines) + "\n"

    s = open(header).read()
    pattern = re.compile(r"#define PARTS_DEFAULT \\\n(?:[^\n]*\\\n)*[^\n]*\n")
    s, n = pattern.subn(lambda _: body, s, count=1)
    if n != 1:
        sys.exit("PARTS_DEFAULT not found in " + header)
    open(header, "w").write(s)


if __name__ == "__main__":
    main()
