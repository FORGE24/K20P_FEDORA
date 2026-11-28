#!/bin/sh
# Push a freshly built kernel (boot.img + modules) to the raphael over the USB
# link and install it without touching fastboot.
#
# Usage: install-kernel-phone.sh <boot.img> <module tree root (has lib/modules)>
set -e
IMG=${1:?boot.img}
MODDIR=${2:?module tree root (contains lib/modules)}
PHONE=root@172.16.42.1
SSH="sshpass -p fedora ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
SCP="sshpass -p fedora scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"

echo "[1/4] copy boot image"
$SCP "$IMG" $PHONE:/tmp/boot-new.img

echo "[2/4] copy modules"
tar -C "$MODDIR" -czf - lib/modules | $SSH $PHONE \
	'rm -rf /lib/modules/*-sm8150 && tar -C / -xzf -'

echo "[3/4] flash boot + depmod"
# NOTE: the boot partition is NOT sda28.  On this device the ABL reads the
# 128 MiB partition that starts with the ANDROID! magic; sda28 is a 64 MiB
# decoy that also carries an old image (writing there changes nothing).
$SSH $PHONE '
	set -e
	BOOT=""
	for p in /dev/sd*[0-9]; do
		h=$(dd if="$p" bs=8 count=1 2>/dev/null | od -An -tx1 | tr -d " \n")
		[ "$h" = "414e44524f494421" ] || continue
		[ "$(blockdev --getsize64 "$p")" = "134217728" ] || continue
		BOOT="$p"
	done
	[ -n "$BOOT" ] || { echo "boot partition not found" >&2; exit 1; }
	echo "boot partition: $BOOT"
	dd if=/tmp/boot-new.img of="$BOOT" bs=1M conv=fsync
	sync
	sz=$(stat -c%s /tmp/boot-new.img)
	dd if="$BOOT" bs=4096 count=$((sz / 4096)) 2>/dev/null | md5sum
	md5sum /tmp/boot-new.img
	depmod -a "$(ls /lib/modules | head -n 1)"
'

echo "[4/4] reboot"
$SSH $PHONE 'systemctl reboot' || true
echo done
