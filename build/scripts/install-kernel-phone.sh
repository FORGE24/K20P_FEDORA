#!/bin/sh
# Push a freshly built kernel (Image.gz+dtb boot.img and its modules) to the
# raphael over the USB link, install it and reboot.
#
# Usage: install-kernel-phone.sh <boot.img> <dir with modules/lib/modules/...>
set -e
IMG=${1:?boot.img}
MODDIR=${2:?module tree root (contains lib/modules)}
PHONE=root@172.16.42.1
SSH="sshpass -p fedora ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"

echo "[1/4] copy boot image"
sshpass -p fedora scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
	"$IMG" $PHONE:/tmp/boot-new.img

echo "[2/4] copy modules"
tar -C "$MODDIR" -czf - lib/modules | $SSH $PHONE 'rm -rf /lib/modules/6.16.9-sm8150 && tar -C / -xzf -'

echo "[3/4] write boot partition (sda28) and depmod"
$SSH $PHONE '
	set -e
	dd if=/tmp/boot-new.img of=/dev/sda28 bs=1M conv=fsync
	sync
	dd if=/dev/sda28 bs=8 count=1 2>/dev/null | head -c 8
	echo
	depmod -a 6.16.9-sm8150
'

echo "[4/4] reboot"
$SSH $PHONE 'systemctl reboot' || true
echo done
