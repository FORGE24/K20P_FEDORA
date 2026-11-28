#!/bin/sh
# Rebuild the working 6.16.9 downstream kernel with:
#   CONFIG_SM_CAMCC_8150=y       -- unblocks rpmhpd sync_state() (ad00000 = camcc),
#                                   which is what stops a6xx_rpmh_start from
#                                   powering up the Adreno 640
#   CONFIG_TOUCHSCREEN_GOODIX=y  -- plus a gt9886 compatible and a DTS node,
#                                   so the panel's touch controller shows up
set -e
cd "$HOME/raphael-build"

echo "[1/5] fresh extract"
rm -rf linux-616-gt
mkdir linux-616-gt
tar -C linux-616-gt -xf linux-6.16.9.tar.xz
cd linux-616-gt
[ -d arch ] || cd */

echo "[2/5] config + dts + goodix patch"
cp ../kernel.config .config
scripts/config --file .config -e SM_CAMCC_8150 -e TOUCHSCREEN_GOODIX
cp ../sm8150-xiaomi-raphael.dts arch/arm64/boot/dts/qcom/
grep -q sm8150-xiaomi-raphael arch/arm64/boot/dts/qcom/Makefile || \
	sed -i 's|^dtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-mtp.dtb$|&\ndtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-xiaomi-raphael.dtb|' \
		arch/arm64/boot/dts/qcom/Makefile
grep -q 'goodix,gt9886' drivers/input/touchscreen/goodix.c || \
	sed -i 's|{ .compatible = "goodix,gt9286" },|&\n\t{ .compatible = "goodix,gt9886" },|' \
		drivers/input/touchscreen/goodix.c
grep -E 'CONFIG_SM_CAMCC_8150|CONFIG_TOUCHSCREEN_GOODIX=' .config

echo "[3/5] olddefconfig"
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig

echo "[4/5] build (-j$(nproc))"
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	Image qcom/sm8150-xiaomi-raphael.dtb modules

echo "[5/5] collect"
mkdir -p ../out-616-gt
cp arch/arm64/boot/Image ../out-616-gt/Image
cp arch/arm64/boot/dts/qcom/sm8150-xiaomi-raphael.dtb ../out-616-gt/raphael.dtb
cp .config ../out-616-gt/kernel.config
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	INSTALL_MOD_PATH="$PWD/../out-616-gt/modules" modules_install
tar -C ../out-616-gt -c -I 'zstd -T0 -3' -f ../raphael-kernel-616-gt.tar.zst .
ls -lh ../raphael-kernel-616-gt.tar.zst
echo DONE
