#!/bin/bash
# This unit's PMIC RTC is dead (hwclock: No such device), so the clock comes up
# as 1970/2026-09 and every TLS handshake fails. Pull the real time from the
# helper on the USB host.
for _ in $(seq 1 30); do
	T=$(curl -s --max-time 3 http://172.16.42.2:8080/time 2>/dev/null)
	case "$T" in
	''|*[!0-9]*) sleep 2; continue ;;
	esac
	[ "$T" -gt 1700000000 ] || { sleep 2; continue; }
	date -u -s "@$T" >/dev/null 2>&1 && exit 0
	sleep 2
done
exit 0
