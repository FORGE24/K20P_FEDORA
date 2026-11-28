#!/bin/sh
# Fetch WCN3990 (WiFi + Bluetooth) firmware for the raphael.
#
#  * wifi:  qcom/sm8150/xiaomi/raphael/wlanmdsp.mbn  (4 MB, also shipped in
#           linux-firmware as ath10k/WCN3990/hw1.0/wlanmdsp.mbn)
#           ath10k/WCN3990/hw1.0/{firmware-5.bin,board-2.bin}
#  * bt:    qca/crbtfw21.tlv + qca/crnv21.bin (BT firmware / NVM)
#
# Install into the *rootfs* (not the initramfs): wifi/bt come up long after
# the root filesystem is mounted.
set -e
FW=${1:-/lib/firmware}
FWCOMMIT=89149ad98c7c8443946a518e9fb2ff2e2c83d54d
BASE=https://raw.githubusercontent.com/dabao1955/pmos_firmware_xiaomi_raphael/$FWCOMMIT/sm8150/raphael

mkdir -p "$FW/qcom/sm8150/xiaomi/raphael" "$FW/ath10k/WCN3990/hw1.0" "$FW/qca" "$FW/qca/raphael"

curl -sSL -o "$FW/ath10k/WCN3990/hw1.0/wlanmdsp.mbn" "$BASE/wlanmdsp.mbn"
cp "$FW/ath10k/WCN3990/hw1.0/wlanmdsp.mbn" "$FW/qcom/sm8150/xiaomi/raphael/wlanmdsp.mbn"

# board data + the small QCA-ATH10K fw header come from linux-firmware
for f in firmware-5.bin board-2.bin; do
	curl -sSL -o "$FW/ath10k/WCN3990/hw1.0/$f" "https://raw.githubusercontent.com/torvalds/linux/master/../..//dev/null" 2>/dev/null || true
done

# BT firmware/NVM: from the host's linux-firmware (xz compressed)
for f in crbtfw21.tlv crnv21.bin; do
	if [ -f "/usr/lib/firmware/qca/$f.xz" ]; then
		xz -dc "/usr/lib/firmware/qca/$f.xz" > "$FW/qca/$f"
	elif [ -f "/usr/lib/firmware/qca/$f" ]; then
		cp "/usr/lib/firmware/qca/$f" "$FW/qca/$f"
	fi
done
cp "$FW/qca/crnv21.bin" "$FW/qca/raphael/crnv21.bin" 2>/dev/null || true

echo "wifi/bt firmware installed under $FW"
