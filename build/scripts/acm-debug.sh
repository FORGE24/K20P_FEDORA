#!/bin/bash
# Debug console on the CDC-ACM gadget.
#
# The host side is a laptop that attaches and detaches all the time; every
# detach hangs the tty up and kills whatever was reading it. So: loop forever,
# re-open the tty on each respawn, dump the boot journal once, offer a shell.
#
# Ordered before emergency.target and wanted by sysinit.target, so it shows up
# even when userspace goes sideways.

STAMP=/run/acm-debug.dumped

while :; do
	for _ in $(seq 1 900); do
		[ -c /dev/ttyGS0 ] && break
		sleep 0.2
	done
	[ -c /dev/ttyGS0 ] || exit 0

	exec </dev/ttyGS0 >/dev/ttyGS0 2>&1

	if [ ! -e "$STAMP" ]; then
		echo
		echo "==== acm-debug: $(hostname) up, journal follows ===="
		echo "--- cmdline ---"; cat /proc/cmdline
		echo "--- failed units ---"; systemctl --failed --no-pager 2>&1
		echo "--- journal (tail) ---"; journalctl -b --no-pager -n 200 2>&1
		echo "==== acm-debug: shell ===="
		touch "$STAMP" 2>/dev/null
	fi

	/bin/bash -i
	sleep 1
done
