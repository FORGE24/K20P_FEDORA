#!/bin/sh
# Build a UEFI-bootable FAT32 "live" medium from the Fedora live ISO and
# flash-ready image. Layout:
#   /EFI/BOOT/BOOTAA64.EFI   (GRUB from the ISO)
#   /EFI/BOOT/grub.cfg
#   /images/pxeboot/vmlinuz, initrd.img
#   /LiveOS/squashfs.img
set -e
cd "$(dirname "$0")/.."

ISO=out/Fedora-Workstation-Live-43.aarch64.iso
IMG=out/live-uefi.img
EX=out/iso-extract

[ -f "$ISO" ] || { echo "missing ISO"; exit 1; }

echo "[1/5] extract from ISO"
rm -rf "$EX"; mkdir -p "$EX"
7z x -y -o"$EX" "$ISO" \
	'EFI/BOOT/*' 'images/pxeboot/vmlinuz' 'images/pxeboot/initrd.img' 'LiveOS/squashfs.img' \
	> /dev/null
ls -l "$EX/EFI/BOOT/" | head
ls -lh "$EX/images/pxeboot/" "$EX/LiveOS/"

echo "[2/5] grub.cfg"
cat > "$EX/EFI/BOOT/grub.cfg" <<'EOF'
set timeout=0
set default=0

menuentry 'Fedora 43 Live (raphael UEFI)' {
	linux /images/pxeboot/vmlinuz root=live:LABEL=LIVE rd.live.image rd.live.overlay.overlayfs=1 quiet
	initrd /images/pxeboot/initrd.img
}
EOF

echo "[3/5] create FAT32 image"
rm -f "$IMG"
mkfs.vfat -C -F 32 -S 4096 -n LIVE "$IMG" $(( 1024 * 1024 * 15 / 4 )) > /dev/null

echo "[4/5] copy files"
du -sm "$EX"
(cd "$EX" && mcopy -i "../../$IMG" -s EFI images LiveOS ::/)

echo "[5/5] verify"
mdir -i "$IMG" ::/ | head
mdir -i "$IMG" ::/LiveOS | head
ls -lh "$IMG"
