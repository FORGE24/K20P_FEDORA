#!/bin/sh
# Put e2fsprogs into build/initramfs so the init can fsck/resize the rootfs
# offline (before mounting it). The initramfs is Alpine/musl, so the tools have
# to come from Alpine, not from the Fedora rootfs.
#
# Needed because: the flashed image is 4G, the partition is 230G, and online
# resize is refused while the superblock carries the "errors" flag left behind
# by hard resets -- so the grow has to happen unmounted, in the initramfs.
set -e
cd "$(dirname "$0")/.."
BASE=${BASE:-https://dl-cdn.alpinelinux.org/alpine/v3.24/main/aarch64}
PKGS="e2fsprogs-1.47.4-r0.apk e2fsprogs-libs-1.47.4-r0.apk libcom_err-1.47.4-r0.apk \
libblkid-2.42.3-r1.apk libuuid-2.42.3-r1.apk libeconf-0.8.3-r0.apk e2fsprogs-extra-1.47.4-r0.apk"
TMP=$(mktemp -d)
for p in $PKGS; do
	curl -sSL -o "$TMP/$p" "$BASE/$p"
	tar -xzf "$TMP/$p" -C "$TMP" 2>/dev/null
done
install -d initramfs/sbin initramfs/usr/sbin initramfs/usr/lib
install -m 0755 "$TMP/sbin/e2fsck" initramfs/sbin/
install -m 0755 "$TMP/usr/sbin/resize2fs" "$TMP/usr/sbin/dumpe2fs" initramfs/usr/sbin/
for l in libext2fs.so.2 libext2fs.so.2.4 libe2p.so.2 libe2p.so.2.3 \
	libcom_err.so.2 libcom_err.so.2.1 libblkid.so.1 libblkid.so.1.1.0 \
	libuuid.so.1 libuuid.so.1.3.0 libss.so.2 libss.so.2.0 \
	libeconf.so.0 libeconf.so.0.8.3; do
	[ -e "$TMP/usr/lib/$l" ] && cp -a "$TMP/usr/lib/$l" initramfs/usr/lib/
done
rm -rf "$TMP"
echo "installed e2fsck/resize2fs/dumpe2fs + libs into build/initramfs"
