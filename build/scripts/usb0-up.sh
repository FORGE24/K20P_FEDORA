#!/bin/bash
# Bring up the USB ECM interface and give it a fixed address.
#
# 172.16.42.1/24 is the postmarketOS convention; 169.254.1.1/16 makes the phone
# reachable from a laptop whose NetworkManager fell back to IPv4 link-local,
# which is what happens when nobody hands out DHCP on this link.
for _ in $(seq 1 150); do
	[ -e /sys/class/net/usb0 ] && break
	sleep 0.2
done
[ -e /sys/class/net/usb0 ] || exit 0

/usr/bin/ip link set usb0 up
/usr/bin/ip addr add 172.16.42.1/24 dev usb0 2>/dev/null
/usr/bin/ip addr add 169.254.1.1/16 dev usb0 2>/dev/null
exit 0
