#!/bin/sh
set -e
cd "$HOME/raphael-build"
rm -rf linux-6.16.9 out
tar -xf linux-6.16.9.tar.xz
cd linux-6.16.9

cp ../kernel.config .config
# remove board nodes that vanilla lacks (audio/slim/fg/uart13), then install
( cd .. && python3 fixdts.py ) || true
cp ../raphael-616.dts arch/arm64/boot/dts/qcom/sm8150-xiaomi-raphael.dts
cp ../panel-ss-ea8076-global.c drivers/gpu/drm/panel/
cp ../sm8150-wcd9340.dtsi arch/arm64/boot/dts/qcom/

grep -q panel-ss-ea8076-global drivers/gpu/drm/panel/Makefile || \
  echo 'obj-$(CONFIG_DRM_PANEL_SS_EA8076_GLOBAL) += panel-ss-ea8076-global.o' >> drivers/gpu/drm/panel/Makefile
grep -q DRM_PANEL_SS_EA8076_GLOBAL drivers/gpu/drm/panel/Kconfig || \
  printf '\nconfig DRM_PANEL_SS_EA8076_GLOBAL\n\ttristate "SS EA8076 Global CMD DSI mode panel"\n\tdepends on OF\n\tselect DRM_MIPI_DSI\n\tselect VIDEOMODE_HELPERS\n' >> drivers/gpu/drm/panel/Kconfig
grep -q sm8150-xiaomi-raphael arch/arm64/boot/dts/qcom/Makefile || \
  sed -i 's|^dtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-mtp.dtb$|&\ndtb-$(CONFIG_ARCH_QCOM)\t+= sm8150-xiaomi-raphael.dtb|' arch/arm64/boot/dts/qcom/Makefile

make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- Image qcom/sm8150-xiaomi-raphael.dtb
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

mkdir -p ../out
cp arch/arm64/boot/Image ../out/Image
cp arch/arm64/boot/dts/qcom/sm8150-xiaomi-raphael.dtb ../out/raphael.dtb
cp .config ../out/kernel.config
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- INSTALL_MOD_PATH="$HOME/raphael-build/out/modules" modules_install
zstd -19 -T4 -f ../out/Image -o ../out/Image.zst
ls -l ../out/Image ../out/raphael.dtb ../out/Image.zst
echo DONE
