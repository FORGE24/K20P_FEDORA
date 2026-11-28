#!/bin/sh
# Build the raphael kernel with:
#   * CONFIG_SM_CAMCC_8150=y   -- the camera clock controller is what keeps
#     rpmhpd's sync_state() pending ("sync_state() pending due to
#     ad00000.clock-controller"), which in turn makes a6xx_rpmh_start fail and
#     leaves the Adreno 640 without power.
#   * CONFIG_TOUCHSCREEN_GOODIX=y + a GT9886 node in the DTS -- the panel's
#     touch controller (goodix@5d on i2c19, irq 122, reset 54, rails 98/100).
set -e
cd "$HOME/raphael-build"

[ -f linux-7.2.3.tar.xz ] || { echo "ERROR: linux-7.2.3.tar.xz not here" >&2; exit 1; }

echo "[1/5] extract"
rm -rf linux-7.2.3 out
tar -xf linux-7.2.3.tar.xz
cd linux-7.2.3

echo "[2/5] drop in config + DTS"
cp ../kernel.config .config
cp ../sm8150-xiaomi-raphael.dts arch/arm64/boot/dts/qcom/
grep -q sm8150-xiaomi-raphael arch/arm64/boot/dts/qcom/Makefile || \
	sed -i 's|^dtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-mtp.dtb$|&\ndtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-xiaomi-raphael.dtb|' \
		arch/arm64/boot/dts/qcom/Makefile

echo "[3/5] goodix: teach the driver about gt9886"
grep -q 'goodix,gt9886' drivers/input/touchscreen/goodix.c || \
	sed -i 's|{ .compatible = "goodix,gt9286" },|&\n\t{ .compatible = "goodix,gt9886" },|' \
		drivers/input/touchscreen/goodix.c

echo "[4/5] build"
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	Image qcom/sm8150-xiaomi-raphael.dtb modules

echo "[5/5] collect"
mkdir -p ../out
cp arch/arm64/boot/Image ../out/Image
cp arch/arm64/boot/dts/qcom/sm8150-xiaomi-raphael.dtb ../out/raphael.dtb
cp .config ../out/kernel.config
cp System.map ../out/System.map
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	INSTALL_MOD_PATH="$PWD/../out/modules" modules_install
tar -C ../out -c -I 'zstd -T0 -3' -f ../raphael-kernel-gpu-touch.tar.zst .
ls -lh ../raphael-kernel-gpu-touch.tar.zst
echo DONE
