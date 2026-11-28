#!/bin/sh
# Non-destructive boot test: load the bring-up initramfs via fastboot into RAM.
set -e
cd "$(dirname "$0")/.."

IMG=${1:-boot.img}
echo "== fastboot devices"
fastboot devices
echo "== erase dtbo (Android overlays would corrupt the mainline DTB)"
fastboot erase dtbo || echo "erase dtbo failed (continuing)"
echo "== fastboot boot $IMG"
fastboot boot "$IMG"

echo "== waiting for USB CDC-ACM gadget"
for i in $(seq 1 90); do
	[ -c /dev/ttyACM0 ] && break
	sleep 1
done
ls -l /dev/ttyACM0 || { echo "no /dev/ttyACM0 - gadget did not come up"; exit 1; }

echo "== capturing 15s of console output"
timeout 15 cat /dev/ttyACM0 > out/ttyGS0.log 2>&1 || true
tail -60 out/ttyGS0.log

echo "== asking the device to reboot into fastboot"
printf 'reboot2\n' > /dev/ttyACM0 || true
sleep 8
fastboot devices || true
