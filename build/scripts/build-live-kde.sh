#!/bin/sh
# Build a UEFI-bootable FAT32 live medium from the Fedora KDE Live aarch64 ISO.
# Layout:
#   /EFI/BOOT/BOOTAA64.EFI + grubaa64.efi (from the ISO)
#   /EFI/BOOT/grub.cfg
#   /boot/aarch64/loader/linux + initrd
#   /LiveOS/squashfs.img
set -e
cd "$(dirname "$0")/.."

EX=out/kde-extract
IMG=out/live-kde.img

[ -f "$EX/LiveOS/squashfs.img" ] || { echo "missing extracted files"; exit 1; }

echo "[1/4] grub.cfg"
cat > "$EX/EFI/BOOT/grub.cfg" <<'EOF'
set timeout=0
set default=0

menuentry 'Fedora KDE Live 44 (raphael UEFI)' {
	linux /boot/aarch64/loader/linux root=live:LABEL=LIVE rd.live.image rd.live.overlay.overlayfs=1 quiet
	initrd /boot/aarch64/loader/initrd
}
EOF

echo "[2/4] create FAT32 image (4K sectors, label LIVE)"
rm -f "$IMG"
mkfs.vfat -C -F 32 -S 4096 -n LIVE "$IMG" 3600000 > /dev/null

echo "[3/4] copy files"
du -sm "$EX"
(cd "$EX" && mcopy -i "../../$IMG" -s EFI boot LiveOS ::/)

echo "[4/4] verify"
mdir -i "$IMG" ::/ | head
mdir -i "$IMG" ::/LiveOS | head
mdir -i "$IMG" ::/boot/aarch64/loader | head
ls -lh "$IMG"
