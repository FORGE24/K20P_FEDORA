#!/bin/sh
# Pack boot.img the same way postmarketOS does for raphael:
#   * Android boot header v0
#   * kernel Image with the DTB appended to it (deviceinfo_append_dtb=true)
#   * 4096 byte pages, base 0x0, kernel @0x8000, ramdisk @0x1000000, tags @0x100
# Usage: mk-bootimg.sh [root=...]   e.g. mk-bootimg.sh root=LABEL=FEDORA
set -e
cd "$(dirname "$0")/.."

KERNEL=out/Image
DTB=out/raphael.dtb
INITRD=out/initramfs.cpio.gz

[ -f "$KERNEL" ] || { echo "missing $KERNEL"; exit 1; }
[ -f "$DTB" ]    || { echo "missing $DTB"; exit 1; }
[ -f "$INITRD" ] || { echo "missing $INITRD"; exit 1; }

mkdir -p out
cat "$KERNEL" "$DTB" > out/Image-dtb

ROOTARG=""
[ -n "$1" ] && ROOTARG=" $1"
CMDLINE="console=tty0 earlycon=msm_geni_serial,0xa90000 loglevel=8 selinux=0${ROOTARG}"

mkbootimg --header_version 0 \
	--kernel out/Image-dtb \
	--ramdisk "$INITRD" \
	--base 0x0 \
	--kernel_offset 0x8000 \
	--ramdisk_offset 0x2000000 \
	--tags_offset 0x100 \
	--pagesize 4096 \
	--cmdline "$CMDLINE" \
	-o out/boot.img

echo "cmdline:$CMDLINE"
ls -lh out/boot.img
