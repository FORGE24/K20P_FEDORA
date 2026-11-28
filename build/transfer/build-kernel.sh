#!/bin/sh
# Build the raphael kernel on the remote machine (x86_64 + aarch64 cross gcc).
# Expects kernel-raphael-src.tar.zst in $HOME/raphael-build.
set -e
cd "$HOME/raphael-build"

echo "[1/5] extract"
rm -rf kernel out
tar --zstd -xf kernel-raphael-src.tar.zst

echo "[2/5] configure"
cd kernel
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig

echo "[3/5] build Image + dtb"
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
	Image qcom/sm8150-xiaomi-raphael.dtb

echo "[4/5] build modules"
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

echo "[5/5] collect"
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
