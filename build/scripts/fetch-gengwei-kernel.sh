#!/bin/sh
# Use the prebuilt kernel from GengWei1997/kernel-deb (7.3.0-rc5-sm8150) with
# our own rootfs/initramfs.  This kernel carries the sm8150 modem/WLAN/GLINK
# support that the plain 6.16.9 tree lacks, and its DTB is the one the working
# Arch port uses.
#
#   boot.img = gzip(Image) + their DTB (appended) + our initramfs
#   modules  = /lib/modules/<ver> on the phone
set -e
OUT=${OUT:-$(dirname "$0")/../out}
VER=kernel-v7.3
DEB=linux-image-xiaomi-raphael.deb
BASE=https://github.com/GengWei1997/kernel-deb/releases/download/$VER

cd "$OUT"
[ -f "$DEB" ] || curl -sSL -o "$DEB" "$BASE/$DEB"
rm -rf gk && mkdir gk && cd gk
ar x ../$DEB && tar --zstd -xf data.tar.zst ./boot ./lib/modules ./usr/lib/linux-image-* 2>/dev/null
KVER=$(ls boot/ | sed -n 's/^vmlinuz-//p' | head -1)
DTB=$(ls usr/lib/linux-image-*/qcom/sm8150-xiaomi-raphael.dtb | head -1)

# their vmlinuz is an EFI zboot; extract the raw Image, then gzip it again
sh ../../../kernel/scripts/extract-vmlinux "boot/vmlinuz-$KVER" > "$OUT/Image73"
gzip -9 -c "$OUT/Image73" > "$OUT/Image73.gz"
cat "$OUT/Image73.gz" "$DTB" > "$OUT/Image73.gz-dtb"

mkbootimg --header_version 0 --kernel "$OUT/Image73.gz-dtb" \
	--ramdisk ../../../out/initramfs.cpio.gz \
	--base 0x0 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 \
	--tags_offset 0x100 --pagesize 4096 \
	--cmdline "console=tty0 earlycon=msm_geni_serial,0xa90000 loglevel=8 ignore_loglevel selinux=0 pmos_root=LABEL=FEDORA pmos_grow=128G" \
	-o "$OUT/boot-gk73.img"
echo "kernel: $KVER"
echo "boot:   $OUT/boot-gk73.img"
echo "modules: ./lib/modules/$KVER"
