#!/bin/sh
# Fetch the vendor Goodix GT9886 (gtx8) driver and its firmware/config blobs.
#
# The driver lives in the pmOS raphael vendor kernel tree; the firmware comes
# from the pmOS firmware package source (dabao1955/pmos_firmware_xiaomi_raphael).
# mainline has no GT9886 support: the mainline goodix driver only does GT9xx,
# and the chip stays in bootloader mode without this driver + firmware.
#
# Usage: fetch-gtx8-driver.sh <kernel-tree> [<firmware-dir>]
set -e
TREE=${1:?kernel tree}
FW=${2:-$(dirname "$0")/../../initramfs/lib/firmware}
COMMIT=35e5c5db1ba4a5cab994638817481220f88b8275
BASE=https://raw.githubusercontent.com/degdag-mohamed/linux/$COMMIT/drivers/input/touchscreen/goodix_driver_gt9886
FWCOMMIT=89149ad98c7c8443946a518e9fb2ff2e2c83d54d
FWBASE=https://raw.githubusercontent.com/dabao1955/pmos_firmware_xiaomi_raphael/$FWCOMMIT/sm8150/raphael

D=$TREE/drivers/input/touchscreen/goodix_driver_gt9886
mkdir -p "$D"
for f in Kconfig Makefile goodix_cfg_bin.c goodix_cfg_bin.h goodix_default_fw.h \
	goodix_gtx8_update.c goodix_ts_core.c goodix_ts_core.h goodix_ts_gesture.c \
	goodix_ts_i2c.c goodix_ts_tools.c xiaomi_touch.h; do
	curl -sSL -o "$D/$f" "$BASE/$f"
done

mkdir -p "$FW"
for f in goodix_gt9886_cfg_f11.bin goodix_gt9886_fw_f11.bin; do
	curl -sSL -o "$FW/$f" "$FWBASE/$f"
done

cat > "$D/Makefile" <<'MKE'
obj-$(CONFIG_TOUCHSCREEN_GOODIX_GTX8) += goodix_gtx8.o
goodix_gtx8-objs := goodix_ts_i2c.o goodix_ts_core.o goodix_cfg_bin.o goodix_gtx8_update.o goodix_ts_gesture.o goodix_ts_tools.o
MKE

grep -q goodix_driver_gt9886 "$TREE/drivers/input/touchscreen/Makefile" || \
	echo 'obj-$(CONFIG_TOUCHSCREEN_GOODIX_GTX8) += goodix_driver_gt9886/' >> "$TREE/drivers/input/touchscreen/Makefile"
grep -q goodix_driver_gt9886 "$TREE/drivers/input/touchscreen/Kconfig" || \
	echo 'source "drivers/input/touchscreen/goodix_driver_gt9886/Kconfig"' >> "$TREE/drivers/input/touchscreen/Kconfig"

# mainline API fixes (6.16): no asm/unaligned.h, no strlcpy, const bin_attribute,
# void platform remove, and no msm/backlight notifier
sed -i 's|#include <asm/unaligned.h>|#include <linux/unaligned.h>|' "$D"/*.[ch]
sed -i 's|strlcpy(|strscpy(|g' "$D"/*.c
sed -i 's|struct bin_attribute \*attr|const struct bin_attribute *attr|g' "$D"/*.c
sed -i 's|#include <drm/msm_drm_notify.h>|/* mainline: no msm drm notifier */|' "$D"/*.[ch]
sed -i 's|#ifdef CONFIG_DRM|#ifdef GOODIX_DRM_NOTIFY|g' "$D"/*.[ch]
python3 - "$D" <<'PY'
import re, sys
D = sys.argv[1]
p = D + "/goodix_ts_core.c"
s = open(p, encoding="utf-8", errors="surrogateescape").read()
s = re.sub(r"[ \t]*INIT_WORK\(&core_data->resume_work, goodix_ts_resume_work\);\n", "", s)
s = re.sub(r"[ \t]*INIT_WORK\(&core_data->suspend_work, goodix_ts_suspend_work\);\n", "", s)
s = re.sub(r"static const struct dev_pm_ops dev_pm_ops = \{.*?\n\};",
           "static const struct dev_pm_ops dev_pm_ops = {\n};", s, flags=re.S)
s = re.sub(r"[ \t]*core_data->bl_notifier\.notifier_call = goodix_bl_state_chg_callback;\n"
           r"[ \t]*if \(backlight_register_notifier.*?\n[ \t]*\}\n", "", s, flags=re.S)
s = re.sub(r"[ \t]*backlight_unregister_notifier\(&core_data->bl_notifier\);\n", "", s)
s = s.replace("static int goodix_ts_remove(struct platform_device *pdev)",
              "static void goodix_ts_remove(struct platform_device *pdev)")
s = s.replace("\tgoodix_ts_sysfs_exit(core_data);\n\treturn 0;\n}",
              "\tgoodix_ts_sysfs_exit(core_data);\n}")
open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)
PY

echo "driver in $D, firmware in $FW"
echo "now: scripts/config --file <tree>/.config -d TOUCHSCREEN_GOODIX -e TOUCHSCREEN_GOODIX_GTX8"
