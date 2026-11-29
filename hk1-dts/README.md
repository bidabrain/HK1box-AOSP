# HK1 Box device tree for the AOSP 14 yukawa kernel (6.1)

- `meson-sm1-hk1box-vontar-x3.dts`: the HK1 Box / Vontar X3 board DTS from flippy's
  kernel tree (https://github.com/unifreq/linux-6.1.y, `arch/arm64/boot/dts/amlogic/`),
  used by ophub/Armbian on this box. External RTL8211F gigabit PHY, AP6335 SDIO Wi-Fi,
  BT on UART_A, SYS LED on GPIOAO_11. Includes `meson-sm1-ac2xx.dtsi` from the kernel.
- `meson-sm1-hk1box-android.dts`: Android overlay (dtbo), like BayLibre's VIM3L one.

`scripts/apply_hk1_kernel.sh` copies both into `~/android/kernel-yukawa/common` and adds
them to the kernel's DTB lists.
