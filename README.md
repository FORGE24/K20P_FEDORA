# K20P_FEDORA —— Xiaomi Redmi K20 Pro (raphael) 跑 Fedora 43

一台 SM8150 手机（`raphael`，Redmi K20 Pro）上把 **Fedora 43 aarch64** 引导起来，
用 USB 网络（ECM）进入系统，可以 `ssh`、可以 `dnf install`。
本文档记录最终可用的方案、每个坑的原因，以及如何从零重建。

> 当前状态、每次踩坑的完整记录见 [docs/status.md](docs/status.md)；
> 启动链分析见 [docs/boot-chain.md](docs/boot-chain.md)。

## 现在能做什么

```bash
ssh root@172.16.42.1          # 密码 fedora（手机通过 USB ECM 组网）
dnf5 install -y nano jq htop  # 需要先在主机上跑 host-share.py
```

- 根文件系统 126G（镜像 4G，首次启动自动 `e2fsck` + `resize2fs` 到 128G）
- `systemctl is-system-running` → `running`
- GNOME 49 已安装、GDM 自动登录 `k20p`（密码 `k20p`），**但屏幕受 GPU 电源域问题阻塞**
- 串口控制台：USB CDC-ACM (`/dev/ttyACM*`, 115200 8N1)，`acm-debug` 提供 root bash

## 主线要求（决策记录）

| 决定 | 原因 |
|---|---|
| boot.img 用 header v0 + appended DTB + gzip 内核 | 未压缩 Image 会被这个 ABL 拒绝（Load Error） |
| 刷机前必须 `fastboot flash vbmeta vbmeta-disabled.img` 并重启 bootloader | 否则 `fastboot boot` 一律 Load Error |
| initramfs 挂 root 用 `findfs LABEL=FEDORA` | busybox 的 `blkid -s/-o` 不生效（只打印整行） |
| 最后一步用 `exec chroot /mnt/root /usr/lib/systemd/systemd` 而非 `switch_root` | busybox switch_root 会自己再 move /proc,/sys,/dev，冲突后失败 |
| GPU/触摸/面板固件放 **initramfs** 里 | 内核在盘挂载前就 probe（当前是 chroot 启动，内核的文件系统根仍是 initramfs） |
| rootfs 在 `unshare -r` 里用 `mke2fs -d` 构建 | RPM 里 `/usr/lib64` 等是 0555，非 root 的 cpio 写不进去（这是第一版镜像残缺的根因） |

## 目录结构

```
docs/                 启动链笔记 + 状态/踩坑记录
build/scripts/        重建用脚本（rootfs / initramfs / boot.img / 手机侧服务）
build/transfer/       远端编译内核用的增量包与补丁（DTS、config、构建脚本）
build/kernel-config   内核 config 基线（pmOS 6.16.9 派生）
build/sm8150-xiaomi-raphael.dts   设备树（含面板、GPU zap-shader、触摸节点）
.device/              fastboot getvar 快照（分区表、容量）
```

## 重建

### 1) 根文件系统（需要 user namespace）

```bash
# build/rpms/*.rpm 需先准备好（Fedora 43 aarch64 的 161 个包）
unshare -r --mount --propagation private sh build/scripts/mk-rootfs.sh
# → build/out/rootfs.img / rootfs.simg（含 dnf/rpm/rpmdb、sshd、usb0 静态地址、acm-debug）
```

### 2) initramfs（含 e2fsprogs、GPU 固件、acm-debug 依赖）

```bash
sh build/scripts/fetch-initramfs-tools.sh     # Alpine 的 e2fsck/resize2fs/dumpe2fs
sh build/scripts/mk-initramfs.sh              # → build/out/initramfs.cpio.gz
```

### 3) boot.img

```bash
mkbootimg --header_version 0 \
  --kernel build/out/Image616.gz-dtb --ramdisk build/out/initramfs.cpio.gz \
  --base 0x0 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 \
  --tags_offset 0x100 --pagesize 4096 \
  --cmdline "console=tty0 earlycon=msm_geni_serial,0xa90000 loglevel=8 ignore_loglevel selinux=0 pmos_root=LABEL=FEDORA pmos_grow=128G" \
  -o build/out/boot-fedora616.img
```

### 4) 刷机

```bash
fastboot flash vbmeta build/out/vbmeta-disabled.img   # 只需一次
fastboot flash boot build/out/boot-fedora616.img
fastboot flash userdata build/out/rootfs.simg
```

### 5) 主机侧：给手机联网 + 时间

```bash
python3 build/scripts/host-share.py    # HTTP CONNECT 代理 :3128 + 时间服务 :8080
```

再在主机上给 USB 网卡配个地址（一次性）：

```bash
sudo nmcli connection add type ethernet ifname enp0s20f0u3 con-name usbphone \
  ipv4.method manual ipv4.addresses 172.16.42.2/24 ipv6.method disabled
sudo nmcli connection up usbphone
```

## 已知未完成

- **GPU**：`a6xx_rpmh_start` 打不开 Adreno 640；根因是 `rpmhpd sync_state() pending due to
  ad00000.clock-controller`（camcc 驱动未启用）。已在新内核里 `CONFIG_SM_CAMCC_8150=y` 验证中。
- **触摸**：Goodix GT9886 已能绑定（`2-005d`），但 regulator 名需大写 `AVDD28-supply`/`VDDIO-supply`。
- GNOME 在 1080x2340 上还需要缩放调整。
