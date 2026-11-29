#!/usr/bin/env python3
"""Patch BayLibre's include/configs/meson64_android.h for the HK1 Box build.

- mmcdev comes from ANDROID_MMCDEV (default "2" = eMMC; the HK1 header sets "1" = TF card)
- board_name hk1box uses DTB and DTBO index 2 (appended after vim3l=0 and vim3=1)
- with ANDROID_SKIP_GPT_VERIFY, a partition table that differs from ${partitions}
  (e.g. an image written to a bigger card) no longer drops the box into fastboot
usage: hk1_uboot_patch.py <meson64_android.h>
"""
import sys


def must_replace(s, old, new):
    if old not in s:
        sys.exit("pattern not found:\n" + old)
    return s.replace(old, new, 1)


def main():
    path = sys.argv[1]
    s = open(path).read()

    s = must_replace(s, '"mmcdev=2\\0"', '"mmcdev=" ANDROID_MMCDEV "\\0"')
    s = must_replace(
        s, "#define CFG_EXTRA_ENV_SETTINGS",
        '#ifndef ANDROID_MMCDEV\n#define ANDROID_MMCDEV "2"\n#endif\n\n#define CFG_EXTRA_ENV_SETTINGS')

    for kind, label in (("dtb_index", "DTB"), ("dtbo_index", "DTBO")):
        old = ('"elif test $board_name = vim3; then " \\\n'
               f'\t\t"echo \\"  Reading {label} for vim3...\\"; " \\\n'
               f'\t\t"setenv {kind} 1;" \\\n')
        new = old + ('\t"elif test $board_name = hk1box; then " \\\n'
                     f'\t\t"echo \\"  Reading {label} for hk1box...\\"; " \\\n'
                     f'\t\t"setenv {kind} 2;" \\\n')
        s = must_replace(s, old, new)

    old = ('"if gpt verify mmc ${mmcdev} ${partitions}; then; " \\\n'
           '\t\t\t"else " \\\n'
           '\t\t\t\t"echo Broken MMC partition scheme;" \\\n'
           '\t\t\t\t"setenv run_fastboot 1;" \\\n'
           '\t\t\t"fi; " \\\n')
    s = must_replace(s, old, "GPT_VERIFY_OR_FASTBOOT \\\n")
    guard = ("#ifdef ANDROID_SKIP_GPT_VERIFY\n"
             "#define GPT_VERIFY_OR_FASTBOOT \"echo Skipping GPT verify;\"\n"
             "#else\n"
             "#define GPT_VERIFY_OR_FASTBOOT \\\n\t\t\t" + old.rstrip(" \\\n") + "\n"
             "#endif\n\n")
    s = must_replace(s, "#define BOOTENV_DEV_FASTBOOT(", guard + "#define BOOTENV_DEV_FASTBOOT(")
    open(path, "w").write(s)


if __name__ == "__main__":
    main()
