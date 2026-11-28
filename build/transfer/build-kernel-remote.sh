#!/bin/sh
# Build raphael kernel on the remote box from vanilla linux-7.2.3 + the v2 DTS.
set -e
cd "$HOME/raphael-build"

echo "[0/6] verify tarball"
xz -t linux-7.2.3.tar.xz

echo "[1/6] extract"
rm -rf linux-7.2.3 out
tar -xf linux-7.2.3.tar.xz

echo "[2/6] drop in config + DTS"
cd linux-7.2.3
cp ../kernel.config .config
cp ../sm8150-xiaomi-raphael.dts arch/arm64/boot/dts/qcom/
grep -q sm8150-xiaomi-raphael arch/arm64/boot/dts/qcom/Makefile || \
	sed -i 's|^dtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-mtp.dtb$|&\ndtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-xiaomi-raphael.dtb|' \
		arch/arm64/boot/dts/qcom/Makefile

echo "[3/6] olddefconfig"
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig

echo "[4/6] Image + dtb"
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	Image qcom/sm8150-xiaomi-raphael.dtb

echo "[5/6] modules"
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

echo "[6/6] collect"
mkdir -p ../out
cp arch/arm64/boot/Image ../out/Image
cp arch/arm64/boot/dts/qcom/sm8150-xiaomi-raphael.dtb ../out/raphael.dtb
cp .config ../out/kernel.config
cp System.map ../out/System.map
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	INSTALL_MOD_PATH="$HOME/raphael-build/out/modules" modules_install
tar -C ../out -c -I 'zstd -T0 -3' -f ../raphael-kernel.tar.zst .
ls -lh ../raphael-kernel.tar.zst
echo DONE
