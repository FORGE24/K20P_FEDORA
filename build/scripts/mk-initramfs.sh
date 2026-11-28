#!/bin/sh
# Pack build/initramfs (Alpine busybox + our /init) into out/initramfs.cpio.gz
set -e
cd "$(dirname "$0")/.."

install -m 0755 scripts/init.sh initramfs/init

( cd initramfs && find . -print0 | cpio --null -o -H newc --quiet | gzip -9 ) \
	> out/initramfs.cpio.gz

ls -lh out/initramfs.cpio.gz
