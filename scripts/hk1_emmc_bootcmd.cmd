echo "HK1 Box: switching the stock bootcmd to the eMMC AOSP 14 chain"
setenv hk1_emmc "mmc dev 1; mmc read 0x1000000 0x2eb000 0x2000; go 0x1000000"
if test "${bootcmd}" != "run hk1_emmc; run storeboot"; then setenv bootcmd "run hk1_emmc; run storeboot"; saveenv; fi
echo "HK1 Box: chainloading AOSP 14 u-boot from TF card"
if fatload mmc 0 0x1000000 u-boot.ext; then go 0x1000000; fi;
if fatload mmc 0:1 0x1000000 u-boot.ext; then go 0x1000000; fi;
