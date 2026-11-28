#!/bin/sh
# Post-processing for the extracted Fedora 43 aarch64 tree so that it can be
# booted on the phone: fstab, machine-id, gettys, selinux off, root password.
set -e
cd "$(dirname "$0")/.."
R=fedora43

# --- identity -------------------------------------------------------------
printf 'k20p\n' > "$R/etc/hostname"
[ -s "$R/etc/machine-id" ] || tr -d '\n' < /proc/sys/kernel/random/uuid | tr -d '-' > "$R/etc/machine-id"

# --- fstab ----------------------------------------------------------------
cat > "$R/etc/fstab" <<'EOF'
LABEL=FEDORA	/	ext4	defaults,noatime	0 1
EOF

# --- selinux: the extracted tree has no labels ----------------------------
mkdir -p "$R/etc/selinux"
cat > "$R/etc/selinux/config" <<'EOF'
SELINUX=disabled
SELINUXTYPE=targeted
EOF

# --- root password: "fedora" ---------------------------------------------
PW=$(openssl passwd -6 -salt k20p fedora)
grep -q '^root:' "$R/etc/shadow" || echo 'root:x:0:0:root:/root:/bin/bash' >> "$R/etc/passwd"
sed -i "s|^root:[^:]*:|root:$PW:|" "$R/etc/shadow"

# --- systemd units --------------------------------------------------------
ln -sf /usr/lib/systemd/system/multi-user.target "$R/etc/systemd/system/default.target"
ln -sf /usr/lib/systemd/system/serial-getty@.service \
	"$R/etc/systemd/system/getty.target.wants/serial-getty@ttyGS0.service" 2>/dev/null || {
		mkdir -p "$R/etc/systemd/system/getty.target.wants"
		ln -sf /usr/lib/systemd/system/serial-getty@.service \
			"$R/etc/systemd/system/getty.target.wants/serial-getty@ttyGS0.service"
	}
mkdir -p "$R/etc/systemd/system/getty.target.wants" "$R/etc/systemd/system/multi-user.target.wants"
ln -sf /usr/lib/systemd/system/getty@.service \
	"$R/etc/systemd/system/getty.target.wants/getty@tty1.service"
ln -sf /usr/lib/systemd/system/sshd.service \
	"$R/etc/systemd/system/multi-user.target.wants/sshd.service"

# journald wants a real /var/log/journal; keep it volatile for now
mkdir -p "$R/var/log" "$R/var/lib/systemd" "$R/var/lib/dbus" "$R/var/cache" "$R/var/tmp"
chmod 1777 "$R/var/tmp" "$R/tmp" 2>/dev/null || true

# --- misc -----------------------------------------------------------------
ln -sf ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true
[ -e "$R/etc/localtime" ] || cp -f "$R/usr/share/zoneinfo/UTC" "$R/etc/localtime" 2>/dev/null || true

echo "rootfs prepared: $(du -sh "$R" | cut -f1)"
