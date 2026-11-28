#!/bin/busybox sh
# Minimal bring-up init for Xiaomi Redmi K20 Pro (raphael).
# Console on the display (tty0) and on a USB CDC-ACM gadget (ttyGS0).

export PATH=/sbin:/bin:/usr/sbin:/usr/bin

# acm_console=1: repoint /dev/console at the ACM gadget before switch_root
CONSOLE_2_USB=$(cat /proc/cmdline 2>/dev/null | tr ' ' '\n' | sed -n 's/^acm_console=//p')

# NOTE: redirecting into a not-yet-existing /dev/ttyGS0 on devtmpfs *creates a
# regular file*. That file then blocks cdc_acm from creating the real node, and
# the gadget looks alive while no data ever flows. Only write when it is a tty.
say() {
	echo "[init] $*" > /dev/tty0 2>/dev/null
	[ -c /dev/ttyGS0 ] && echo "[init] $*" > /dev/ttyGS0 2>/dev/null
	return 0
}

banner() {
	echo
	echo "==================== $* ===================="
}

say "start"
mount -t proc     proc    /proc   2>/dev/null
mount -t sysfs    sysfs   /sys    2>/dev/null
mount -t devtmpfs devtmpfs /dev   2>/dev/null
mkdir -p /dev/pts /run /tmp /sys/kernel/config /mnt/root
# drop a stale regular file left by an earlier buggy init
[ -e /dev/ttyGS0 ] && [ ! -c /dev/ttyGS0 ] && rm -f /dev/ttyGS0
mount -t devpts devpts /dev/pts 2>/dev/null
mount -t tmpfs  tmpfs   /run    2>/dev/null
mount -t tmpfs  tmpfs   /tmp    2>/dev/null

say "proc/sys/dev mounted"

# if the previous boot died, pstore has the log: collect it now, print it as
# soon as the USB console exists (below)
: > /tmp/pstore.txt
mkdir -p /sys/fs/pstore
if mount -t pstore pstore /sys/fs/pstore 2>/dev/null; then
	for f in /sys/fs/pstore/*; do
		[ -f "$f" ] || continue
		{
			echo
			echo "===== PREVIOUS BOOT LOG: $f ====="
			tail -c 20000 "$f"
			echo "===== end ====="
		} >> /tmp/pstore.txt
	done
fi
banner "raphael initramfs up"
cat /proc/version

# ---------------------------------------------------------------- USB gadget
setup_gadget() {
	# legacy g_ether (CONFIG_USB_ETH=y) grabs the UDC at boot; take it back
	if [ -d /sys/bus/platform/drivers/g_ether ]; then
		for dev in /sys/bus/platform/drivers/g_ether/*; do
			[ -e "$dev" ] || continue
			n=$(basename "$dev")
			echo "$n" > /sys/bus/platform/drivers/g_ether/unbind 2>/dev/null &&
				say "unbound g_ether:$n"
		done
	fi
	mount -t configfs none /sys/kernel/config 2>/dev/null

	G=/sys/kernel/config/usb_gadget/g1
	mkdir -p "$G" || { say "gadget: mkdir failed"; return 0; }

	echo 0x1d6b > "$G/idVendor"
	echo 0x0104 > "$G/idProduct"
	echo 0x0100 > "$G/bcdDevice"
	echo 0x0200 > "$G/bcdUSB"

	mkdir -p "$G/strings/0x409"
	echo "k20p"          > "$G/strings/0x409/serialnumber"
	echo "Xiaomi"        > "$G/strings/0x409/manufacturer"
	echo "Redmi K20 Pro" > "$G/strings/0x409/product"

	mkdir -p "$G/configs/c.1/strings/0x409"
	echo "ecm+acm"        > "$G/configs/c.1/strings/0x409/configuration"
	echo 250             > "$G/configs/c.1/MaxPower"

	# ECM first: it gives the host a plain cdc_ether interface (usb0), which is
	# a lot more robust than the ACM data path on this dwc3 controller.
	if mkdir -p "$G/functions/ecm.usb0" 2>/dev/null; then
		ln -sfn "$G/functions/ecm.usb0" "$G/configs/c.1/ecm.usb0" 2>/dev/null &&
			say "gadget: ecm function ready"
	else
		rmdir "$G/functions/ecm.usb0" 2>/dev/null
		say "gadget: ecm not supported by kernel"
		# fall back to RNDIS, which Windows and Linux both know
		if mkdir -p "$G/functions/rndis.usb0" 2>/dev/null; then
			ln -sfn "$G/functions/rndis.usb0" "$G/configs/c.1/rndis.usb0" 2>/dev/null &&
				say "gadget: rndis function ready"
		fi
	fi

	mkdir -p "$G/functions/acm.usb0"
	ln -sfn "$G/functions/acm.usb0" "$G/configs/c.1/acm.usb0" 2>/dev/null

	i=0
	while [ $i -lt 480 ]; do
		UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1)
		[ -n "$UDC" ] || { i=$((i+1)); sleep 0.25; continue; }
		if echo "$UDC" > "$G/UDC" 2>/tmp/gerr; then
			say "gadget: bound to $UDC"
			return 0
		fi
		i=$((i+1)); sleep 0.25
	done
	say "gadget: bind failed ($(cat /tmp/gerr 2>/dev/null))"
}

say "setting up gadget"
setup_gadget

# shells first: nothing below may block the console
( while [ ! -c /dev/ttyGS0 ]; do sleep 0.2; done
  while true; do sh -i </dev/ttyGS0 >/dev/ttyGS0 2>&1; sleep 1; done ) &
SHELL_LOOP_GS=$!
( while true; do sh -i </dev/tty0  >/dev/tty0  2>&1; sleep 1; done ) &
SHELL_LOOP_TTY0=$!
say "gadget done"

# ------------------------------------------------------------------- consoles
for i in $(seq 1 30); do
	[ -c /dev/ttyGS0 ] && break
	sleep 0.2
done

{
	echo "--- /proc/cmdline ---"
	cat /proc/cmdline
	echo "--- block devices ---"
	ls -l /dev/sd* 2>/dev/null
} > /dev/tty0 2>/dev/null
[ -c /dev/ttyGS0 ] && timeout 2 sh -c 'dmesg | tail -n 40 > /dev/ttyGS0' 2>/dev/null

# the previous boot's tail (panic / watchdog / systemd) is more valuable than
# anything else on this console -- dump it first. Wait for the host to attach
# to the ACM port, otherwise the first kilobytes are lost.
if [ -c /dev/ttyGS0 ] && [ -s /tmp/pstore.txt ]; then
	sleep 2
	{
		echo "===== PSTORE BEGIN ====="
		cat /tmp/pstore.txt
		echo "===== PSTORE END ====="
	} > /dev/ttyGS0 2>/dev/null
fi

# (shells are started right after the gadget setup)

banner "shells: ttyGS0 (usb) and tty0 (display)"
say "ready"

# final state block, stays visible on the screen for debugging
{
	echo
	echo "===== STATE ====="
	echo "udc: $(ls /sys/class/udc 2>/dev/null)"
	echo "gadget UDC file: $(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null)"
	echo "ttyGS0: $(ls -l /dev/ttyGS0 2>/dev/null)"
	echo "c1: $(ls /sys/kernel/config/usb_gadget/g1/configs/c.1/ 2>/dev/null | tr '\n' ' ')"
	echo "funcs: $(ls /sys/kernel/config/usb_gadget/g1/functions/ 2>/dev/null | tr '\n' ' ')"
	echo "gerr: $(cat /tmp/gerr 2>/dev/null)"
	echo "block: $(ls /dev/sd* 2>/dev/null | tr '\n' ' ')"
	echo "================="
} > /dev/tty0 2>/dev/null

# debug builds: come back to fastboot by themselves so iterations need no hands
DBG_T=$(cat /proc/cmdline | tr ' ' '\n' | sed -n 's/^dbg_timeout=//p')
if [ -n "$DBG_T" ]; then
	( sleep "$DBG_T"; /sbin/reboot2; reboot -f; echo b > /proc/sysrq-trigger ) &
	DBG_PID=$!
	say "auto reboot to fastboot in ${DBG_T}s"
fi

# ---------------------------------------------------------------------- root
# only pmos_root= counts: ABL adds its own root=PARTUUID=... to the cmdline
ROOT=$(cat /proc/cmdline | tr ' ' '\n' | sed -n 's/^pmos_root=//p')

if [ -n "$ROOT" ] && [ "$ROOT" != "/dev/ram" ]; then
	case "$ROOT" in
	UUID=*|LABEL=*)
		# busybox blkid ignores "-s LABEL -o value" and prints the whole
		# line, so the old hand-rolled scan never matched anything.
		# findfs does the right thing (and is instant).
		DEV=""
		for i in $(seq 1 100); do
			DEV=$(findfs "$ROOT" 2>/dev/null)
			[ -n "$DEV" ] && [ -b "$DEV" ] && break
			DEV=""
			sleep 0.2
		done
		;;
	*)       DEV="$ROOT" ;;
	esac

	for i in $(seq 1 50); do
		[ -b "$DEV" ] && break
		sleep 0.2
	done

	# pmos_grow=128G: the flashed image is 4G but the partition is 230G.
	# Done offline, before mounting: e2fsck also clears the "filesystem has
	# errors" flag that otherwise makes the kernel refuse online resize.
	GROW=$(cat /proc/cmdline | tr ' ' '\n' | sed -n 's/^pmos_grow=//p')
	if [ -n "$GROW" ] && [ -b "$DEV" ]; then
		CUR=$(dumpe2fs -h "$DEV" 2>/dev/null | sed -n 's/^Block count:[[:space:]]*//p')
		case "$GROW" in
		*G) WANT=$(( ${GROW%G} * 1024 * 1024 * 1024 / 4096 )) ;;
		*M) WANT=$(( ${GROW%M} * 1024 * 1024 / 4096 )) ;;
		*)  WANT=0 ;;
		esac
		# /dev/kmsg so the log survives into the booted system (dmesg)
		klog() {
			echo "[init] $*" > /dev/kmsg 2>/dev/null
			echo "[init] $*" > /dev/tty0 2>/dev/null
		}
		klog "grow: dev=$DEV cur=${CUR:-?} want=$WANT"
		if [ -n "$CUR" ] && [ "$WANT" -gt 0 ] && [ "$CUR" -lt "$WANT" ]; then
			klog "grow: e2fsck start"
			e2fsck -f -y "$DEV" > /dev/tty0 2>&1
			klog "grow: e2fsck rc=$?"
			klog "grow: resize2fs $GROW start"
			resize2fs "$DEV" "$GROW" > /dev/tty0 2>&1
			klog "grow: resize2fs rc=$?"
			klog "grow: now $(dumpe2fs -h "$DEV" 2>/dev/null | sed -n 's/^Block count:[[:space:]]*//p') blocks"
		fi
	fi

	banner "mounting root $DEV"
	say "mounting root $DEV"
	T0=$(cut -d' ' -f1 /proc/uptime)
	if mount -t ext4 -o rw "$DEV" /mnt/root; then
		T1=$(cut -d' ' -f1 /proc/uptime)
		say "root mounted in $(( ${T1%.*} - ${T0%.*} ))s"
		if [ "$CONSOLE_2_USB" = "1" ] && [ -s /mnt/root/console.log ]; then
			# a previous boot left the console capture on disk: show it
			{
				echo
				echo "===== PREVIOUS SYSTEMD CONSOLE (from disk) ====="
				tail -c 30000 /mnt/root/console.log
				echo
				echo "===== end ====="
			} > /dev/ttyGS0 2>/dev/null
			: > /mnt/root/console.log
		fi
		# kill the debug shells first: pidof needs /proc, which is about to move
		kill "$SHELL_LOOP_GS" "$SHELL_LOOP_TTY0" 2>/dev/null
		for p in $(pidof sh); do
			[ "$p" = "1" ] || kill -9 "$p" 2>/dev/null
		done
		# keep a write-only handle on the ACM console: after /dev moves away the
		# path is gone, but this fd still reaches the host
		exec 9<>/dev/ttyGS0 2>/dev/null
		mkdir -p /mnt/root/proc /mnt/root/sys /mnt/root/dev /mnt/root/run
		mount --move /proc /mnt/root/proc 2>/dev/null || echo "[init] WARN move /proc" >&9
		mount --move /sys  /mnt/root/sys  2>/dev/null || echo "[init] WARN move /sys" >&9
		mount --move /dev  /mnt/root/dev  2>/dev/null || echo "[init] WARN move /dev" >&9
		if [ "$CONSOLE_2_USB" = "1" ]; then
			# systemd writes fatal messages to /dev/console; point it at the
			# gadget so they show up on the host console
			rm -f /mnt/root/dev/console
			ln -s ttyGS0 /mnt/root/dev/console
		fi
		banner "chroot -> fedora"
		[ -n "$DBG_PID" ] && kill "$DBG_PID" 2>/dev/null
		# chroot+exec instead of switch_root: busybox switch_root insists on
		# moving /proc,/sys,/dev itself and bails out when they are already
		# moved, which left PID 1 sitting in the initramfs
		echo "[init] chroot $DEV -> systemd" >&9
		# exec is essential: systemd must BE pid 1, a forked child refuses to run
		exec chroot /mnt/root /usr/lib/systemd/systemd
		echo "[init] chroot returned rc=$? -- still in initramfs" >&9
	else
		banner "root mount FAILED, staying in initramfs"
		say "root mount FAILED"
	fi
fi

while true; do sleep 3600; done
