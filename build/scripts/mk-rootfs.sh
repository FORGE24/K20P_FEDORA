#!/bin/sh
# Build a complete Fedora rootfs image for raphael from build/rpms.
#
# Must run as root, or inside a user namespace:
#     unshare -r --mount --propagation private sh build/scripts/mk-rootfs.sh
# The namespace matters twice:
#   * /usr/lib64 etc. come out of the rpms as 0555, a non-root cpio cannot
#     write into them (that is why the 2026-11-27 build lost glibc and 100+
#     other packages, and why systemd died with "Attempted to kill init");
#   * mke2fs -d copies the uid/gid it sees, so the files must look root-owned.
set -eu
cd "$(dirname "$0")/.."

R=rootfs
IMG=out/rootfs.img
SIMG=out/rootfs.simg

[ "$(id -u)" = 0 ] || { echo "run me under 'unshare -r' (or as root)" >&2; exit 1; }

echo "[1/5] extracting $(ls rpms/*.rpm | wc -l) rpms -> $R"
rm -rf "$R"
mkdir -p "$R"
fail=0
for r in rpms/*.rpm; do
	rpm2cpio "$r" | ( cd "$R" && cpio -idm --no-preserve-owner --quiet ) || { echo "FAILED: $r" >&2; fail=1; }
done
[ "$fail" = 0 ] || { echo "extraction had failures, aborting" >&2; exit 1; }

echo "[2/5] post-processing"
printf 'k20p\n' > "$R/etc/hostname"
[ -s "$R/etc/machine-id" ] || tr -d '\n' < /proc/sys/kernel/random/uuid | tr -d '-' > "$R/etc/machine-id"

cat > "$R/etc/fstab" <<'EOF'
LABEL=FEDORA	/	ext4	defaults,noatime	0 1
EOF

mkdir -p "$R/etc/selinux"
printf 'SELINUX=disabled\nSELINUXTYPE=targeted\n' > "$R/etc/selinux/config"

PW=$(openssl passwd -6 -salt k20p fedora)
grep -q '^root:' "$R/etc/shadow" || echo 'root:x:0:0:root:/root:/bin/bash' >> "$R/etc/passwd"
sed -i "s|^root:[^:]*:|root:$PW:|" "$R/etc/shadow"

mkdir -p "$R/etc/systemd/system/getty.target.wants" \
	"$R/etc/systemd/system/multi-user.target.wants" \
	"$R/etc/systemd/system/sysinit.target.wants" \
	"$R/etc/systemd/system/emergency.target.wants"
ln -sf /usr/lib/systemd/system/multi-user.target "$R/etc/systemd/system/default.target"
# no serial-getty on ttyGS0: acm-debug owns that tty (a getty and a bash on the
# same port fight over it and the host sees neither)
ln -sf /usr/lib/systemd/system/getty@.service \
	"$R/etc/systemd/system/getty.target.wants/getty@tty1.service"
ln -sf /usr/lib/systemd/system/sshd.service \
	"$R/etc/systemd/system/multi-user.target.wants/sshd.service"

# USB ACM debug console, even if the boot ends up in emergency mode
install -m 0755 scripts/acm-debug.sh "$R/usr/local/bin/acm-debug.sh"
install -m 0644 scripts/acm-debug.service "$R/etc/systemd/system/acm-debug.service"
ln -sf ../acm-debug.service "$R/etc/systemd/system/sysinit.target.wants/acm-debug.service"
ln -sf ../acm-debug.service "$R/etc/systemd/system/emergency.target.wants/acm-debug.service"

# ssh over the USB ECM link: sshd + a static address on usb0
install -m 0755 scripts/usb0-up.sh "$R/usr/local/bin/usb0-up.sh"
install -m 0644 scripts/usb0-up.service "$R/etc/systemd/system/usb0-up.service"
ln -sf ../usb0-up.service "$R/etc/systemd/system/multi-user.target.wants/usb0-up.service"
grep -q '^PermitRootLogin' "$R/etc/ssh/sshd_config" ||
	echo 'PermitRootLogin yes' >> "$R/etc/ssh/sshd_config"
grep -q '^PasswordAuthentication' "$R/etc/ssh/sshd_config" ||
	echo 'PasswordAuthentication yes' >> "$R/etc/ssh/sshd_config"

# /usr/sbin is a %%post artefact of the filesystem rpm, not shipped as a file;
# without it everything that calls /usr/sbin/... (sshd, nologin, ...) breaks
[ -e "$R/usr/sbin" ] || ln -sfn bin "$R/usr/sbin"

# dbus.service is an alias created by the dbus-broker %%post scriptlet
ln -sfn /usr/lib/systemd/system/dbus-broker.service "$R/etc/systemd/system/dbus.service"

# PAM configs come from authselect (not in the rpm set), so sshd falls back to
# its own shadow-based auth instead of a broken PAM stack
mkdir -p "$R/etc/ssh/sshd_config.d"
echo 'UsePAM no' > "$R/etc/ssh/sshd_config.d/00-nopam.conf"

# os-release from this rpm set carries no VERSION_ID, so dnf cannot resolve
# $releasever and every metalink URL comes out literally ".../fedora-$releasever"
grep -q '^VERSION_ID=' "$R/etc/os-release" || echo 'VERSION_ID=43' >> "$R/etc/os-release"

# this unit's PMIC RTC is dead (hwclock: No such device): take the time from the
# helper running on the USB host, otherwise every TLS handshake fails
install -m 0755 scripts/phone-time.sh "$R/usr/local/bin/phone-time.sh"
install -m 0644 scripts/phone-time.service "$R/etc/systemd/system/phone-time.service"
ln -sf ../phone-time.service "$R/etc/systemd/system/multi-user.target.wants/phone-time.service"

# ca-certificates ships no extracted bundle; generate it on first boot
cat > "$R/etc/systemd/system/ca-trust-extract.service" <<'CAEOF'
[Unit]
Description=Generate the CA trust bundle
ConditionPathExists=!/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem
[Service]
Type=oneshot
ExecStart=/usr/bin/update-ca-trust
[Install]
WantedBy=sysinit.target
CAEOF
ln -sf ../ca-trust-extract.service "$R/etc/systemd/system/sysinit.target.wants/ca-trust-extract.service"

# mount points the 2026-11-27 image was missing
mkdir -p "$R/proc" "$R/sys" "$R/dev" "$R/run" "$R/tmp"
mkdir -p "$R/var/log/journal" "$R/var/lib/systemd" "$R/var/lib/dbus" "$R/var/cache" "$R/var/tmp"
chmod 1777 "$R/tmp" "$R/var/tmp"
chmod 755 "$R/var/log/journal"

# Register everything in the rpm database, otherwise dnf believes the system is
# empty and every "dnf install" tries to reinstall glibc and dies on conflicts.
echo "[3/5] rpmdb"
R_ABS=$(cd "$R" && pwd)
rpm --root="$R_ABS" --ignorearch --justdb --nodeps --noscripts --nosignature \
	--notriggers --force -i rpms/*.rpm >/dev/null 2>&1 ||
	echo "WARN: rpmdb import failed (dnf install will complain about conflicts)" >&2

echo "[4/5] mke2fs -> $IMG"
rm -f "$IMG" "$SIMG"
mke2fs -q -t ext4 -b 4096 -L FEDORA -d "$R" "$IMG" 4G

echo "[5/5] img2simg -> $SIMG"
img2simg "$IMG" "$SIMG"

echo "tree: $(du -sh "$R" | cut -f1)  img: $(ls -lh "$IMG" | awk '{print $5}')  sparse: $(ls -lh "$SIMG" | awk '{print $5}')"
