# raphael 启动链笔记（对照 postmarketOS 的做法）

## 1. 硬件侧的启动顺序

```
PON → XBL (SBL) → ABL (Android Bootloader, LK 派生) → boot.img
```

- **XBL/SBL**：高通签名固件，初始化 DDR、UFS、PMIC，然后加载 ABL。
- **ABL**：读 `boot` 分区头，把 kernel/ramdisk 解到内存，按 `dtbo` 分区给 DTB 打 overlay，
  再跳进 kernel。`unlocked:yes` 时允许 `fastboot boot` 直接把镜像塞进内存跑，不改 flash。
- **dtbo 分区**：存的是 Android 的 DT overlay。ABL 会把它套到 boot.img 里的 DTB 上，
  主线的 DTB 被 overlay 打上 Android 的节点后经常直接崩。所以 pmOS 文档要求
  **先 `fastboot erase dtbo`**。我们这次不擦，但用 v0 + appended DTB，
  ABL 仍然会尝试应用 dtbo —— 若起不来，第一件事就是擦 dtbo。
- **vbmeta**：AVB 校验。解锁状态下一般可忽略；pmOS 的 deviceinfo 里有
  `deviceinfo_flash_fastboot_partition_vbmeta="vbmeta"`，安装时会刷一个空的 vbmeta
  关掉 verity/verification。

## 2. pmOS 的 boot.img 参数（deviceinfo）

```
deviceinfo_generate_bootimg="true"
deviceinfo_header_version="0"          # Android boot header v0
deviceinfo_append_dtb="true"           # DTB 追加在 kernel Image 后面
deviceinfo_flash_offset_base="0x00000000"
deviceinfo_flash_offset_kernel="0x00008000"
deviceinfo_flash_offset_ramdisk="0x00000000"
deviceinfo_flash_offset_tags="0x00000100"
deviceinfo_flash_pagesize="4096"
deviceinfo_rootfs_image_sector_size="4096"   # UFS 4Kn
```

boot-deploy 对 `append_dtb=true` 的实现就是：

```sh
cat Image raphael.dtb > Image-dtb
mkbootimg --header_version 0 --kernel Image-dtb --ramdisk initramfs.cpio.gz \
          --base 0x0 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 \
          --tags_offset 0x100 --pagesize 4096 --cmdline "..."
```

注意 pmOS 的 deviceinfo 里 ramdisk offset 写的是 0，实际会与 kernel 重叠；
本仓库的打包脚本改用标准的 `0x1000000`。

## 3. cmdline

pmOS 给 raphael 的 `kernel-cmdline.conf`：

```
console=tty0
earlycon=msm_geni_serial,0xa90000
```

- `console=tty0`：内核日志直接打到屏幕上，这是没有串口时唯一的调试通道。
- `earlycon=msm_geni_serial,0xa90000`：GENI 调试串口，机器上没有引出测试点，基本用不上。
- 我们自己再加 `pmos_root=LABEL=FEDORA`，让 initramfs 知道去哪找根分区。

## 4. pmOS initramfs 干的事

1. 挂 `/proc /sys /dev`，起 udev/mdev。
2. 用 configfs 建 USB gadget（pmOS 默认 RNDIS，网段 172.16.42.1/24），
   起 telnet/ssh 调试通道 —— 屏幕没起来时靠这个救命。
3. 找根分区：先看 cmdline 的 `pmos_root=`，否则扫 `userdata`/`system` 等分区，
   支持把 rootfs 镜像文件放在分区里再 losetup 挂载。
4. `switch_root` 到根分区的 `/sbin/init`（pmOS 是 OpenRC，Fedora 是 systemd）。

## 5. 本仓库对 Fedora 的改动

- 内核：7.2.3 + v2 raphael DTS（`sm8150-xiaomi-raphael.dts`），
  pmOS 的 config 加上 `DRM_PANEL_SAMSUNG_AMS639RQ08=y`、`USB_CONFIGFS_ACM=y`、
  `PSTORE_RAM=y`。
- initramfs：Alpine minirootfs + 自写 `/init`，起 **CDC-ACM 串口**（`/dev/ttyGS0`）
  和 RNDIS，然后按 `pmos_root=` 挂 ext4 根并 switch_root 到
  `/usr/lib/systemd/systemd`。
- 根文件系统：Fedora 43 aarch64，用 dnf 无 root 下载 RPM 后 `rpm2cpio` 解包，
  `mke2fs -d` 打成 4096 块大小的 ext4 镜像（UFS 4Kn 要求）。
