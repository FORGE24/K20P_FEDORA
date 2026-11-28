#!/bin/sh
# Build the pmOS 6.16.y raphael kernel on the remote box.
set -e
cd "$HOME/raphael-build"

echo "[0/6] extract"
rm -rf linux-downstream-linux-xiaomi-6.16.y out
tar -xzf linux-xiaomi-6.16.y.tar.gz
cd linux-downstream-linux-xiaomi-6.16.y

echo "[1/6] config"
cp ../kernel.config .config
grep -q 'sm8150-xiaomi-raphael' arch/arm64/boot/dts/qcom/Makefile || \
	sed -i 's|^dtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-mtp.dtb$|&\ndtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-xiaomi-raphael.dtb|' \
		arch/arm64/boot/dts/qcom/Makefile
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig

echo "[2/6] Image + dtb"
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	Image qcom/sm8150-xiaomi-raphael.dtb

echo "[3/6] modules"
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

echo "[4/6] collect"
mkdir -p ../out
cp arch/arm64/boot/Image ../out/Image
cp arch/arm64/boot/dts/qcom/sm8150-xiaomi-raphael.dtb ../out/raphael.dtb
cp .config ../out/kernel.config
cp System.map ../out/System.map
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	INSTALL_MOD_PATH="$HOME/raphael-build/out/modules" modules_install

echo "[5/6] pack"
zstd -19 -T4 -f ../out/Image -o ../out/Image.zst
ls -l ../out/Image ../out/raphael.dtb ../out/Image.zst
echo DONE
