# raphael 跑 Fedora 43 —— 状态（2026-11-28 13:50）

## 现在是什么状态

**Fedora 43 aarch64 在手机上跑起来了，可以 SSH 进去。**

```
$ ssh root@172.16.42.1       # 密码 fedora
Linux k20p 6.16.9-sm8150 aarch64
NAME="Fedora Linux"  VERSION="43 (Forty Three)"
systemctl is-system-running → running   (0 failed units)
Startup finished in 1.747s (kernel) + 3.114s (userspace) = 4.861s
```

- 磁盘：userdata 分区 230G，根文件系统已扩到 **126G（可用 120G）**，见下面「扩容」。
- 内核：pmOS 的 `6.16.9-sm8150`，boot 分区 `/dev/sda28`，rootfs `userdata` = `/dev/sda31`（ext4 4K 块，LABEL=FEDORA）。
- 网络：USB gadget 走 **ECM**，手机 `usb0` = `172.16.42.1/24` + `169.254.1.1/16`；
  主机侧出现 `enp0s20f0u3`（MAC `5a:8d:f4:1f:74:dd`），内核自动加载 `cdc_ether`。
- 串口：ACM 也还在，`/dev/ttyACM*` 115200 8N1，acm-debug 给 root bash（断线可重连）。

### 主机侧一次性配置（NetworkManager）

```bash
sudo nmcli connection add type ethernet ifname enp0s20f0u3 con-name usbphone \
  ipv4.method manual ipv4.addresses 172.16.42.2/24 ipv6.method disabled
sudo nmcli connection up usbphone
```

（接口名会随插的 USB 口变化，用 `ip -br link | grep -v -e lo -e eno -e wl` 找那个新出现的。
不开 DHCP 也能救：手机同时监听 `169.254.1.1/16`，主机回退到 link-local 时也能通。）

## 走到这一步踩的坑（都已在脚本里修掉）

| 现象 | 真因 | 修法 |
|---|---|---|
| `exec systemd: No such file or directory` | 140 个 RPM 里 **102 个解包失败**（RPM 里 `/usr/lib64` 是 0555，非 root 的 cpio 写不进去，脚本只打 WARN），glibc 的 libc/ld-linux 根本没进镜像 | `mk-rootfs.sh` 在 `unshare -r` 里重建，`/usr/lib64` 从 96 项回到 831 项 |
| `Attempted to kill init! exitcode=0x100` | 上一条的直接后果：动态链接器缺失 → systemd 加载失败 → PID 1 退出 | 同上 |
| 8 秒一轮重启 | panic 后没人喂 PMIC 看门狗（`CONFIG_PANIC_TIMEOUT=-1` 不会自己重启） | 同上 |
| `mount /mnt/root/proc: No such file` | 镜像里没有 `/proc`、`/sys` 目录 | init 里 `mkdir -p` + 镜像补目录 |
| `Can't lookup blockdev` / DEV 为空 | busybox 的 `blkid` 不支持 `-s LABEL -o value`（只打印整行） | 改用 `findfs "$ROOT"` |
| gadget 枚举成功但串口没数据 | init 早期 `> /dev/ttyGS0` 在 devtmpfs 上**建出普通文件**，挡住 cdc_acm 建设备节点 | 先判 `[ -c ]` 再写，早期先 `rm` 掉残留文件 |
| PID 1 留在 initramfs | busybox `switch_root` 会自己再 move /proc,/sys,/dev，我们已经手动 move 过 → 它失败退出 | 改成 `exec chroot /mnt/root /usr/lib/systemd/systemd`（`exec` 是关键，systemd 必须自己是 PID 1） |
| 满屏 `sleep: not found` / `can't open /dev/tty0` | 调试 shell 循环在切根后成孤儿，busybox 没了、/dev 也搬走了 | 切根前杀掉所有调试 shell |
| `sshd: Unable to locate executable '/usr/sbin/sshd'` | `/usr/sbin` 是 `filesystem` 包的 `%post` 产物，不是文件；镜像里没有它 | `ln -sfn bin /usr/sbin`（脚本里补上） |
| `dbus.socket: Socket service dbus.service not loaded` | `dbus.service` 是 dbus-broker 包 `%post` 建的别名 | 建 `dbus.service → dbus-broker.service` 软链 |
| ssh 密码登不进 | `/etc/pam.d/system-auth`、`password-auth` 来自 authselect 包（不在 RPM 集里），PAM 栈是残的 | sshd 侧 `UsePAM no`（`sshd_config.d/00-nopam.conf`），走 shadow 校验；以后装了 authselect 可以再打开 |
| `usb0` 起不来 | `usb0-up.service` 调 `/sbin/ip` → `/usr/sbin/ip` → 没有 `/usr/sbin` | 同上补 `/usr/sbin`；脚本里改用 `/usr/bin/ip` |

## 产物 / 怎么重建

```
build/scripts/mk-rootfs.sh        # RPM → rootfs.img/.simg（必须在 unshare -r 里跑）
build/scripts/mk-initramfs.sh     # init.sh → initramfs.cpio.gz
build/scripts/init.sh             # initramfs 的 /init（gadget/findfs/chroot）
build/scripts/acm-debug.sh|service# 串口调试 shell
build/scripts/usb0-up.sh|service  # usb0 固定地址
build/scripts/mk-bootimg.sh       # 早期版本，cmdline 现在是手工拼的
```

一键重建：

```bash
unshare -r --mount --propagation private sh build/scripts/mk-rootfs.sh
sh build/scripts/mk-initramfs.sh
mkbootimg --header_version 0 --kernel build/out/Image616.gz-dtb \
  --ramdisk build/out/initramfs.cpio.gz --base 0x0 --kernel_offset 0x8000 \
  --ramdisk_offset 0x1000000 --tags_offset 0x100 --pagesize 4096 \
  --cmdline "console=tty0 earlycon=msm_geni_serial,0xa90000 loglevel=8 ignore_loglevel selinux=0 pmos_root=LABEL=FEDORA" \
  -o build/out/boot-fedora616.img
fastboot flash boot build/out/boot-fedora616.img
fastboot flash userdata build/out/rootfs.simg
```

## 包管理（dnf）—— 已可用

手机上的 `dnf5 5.2.18` + `rpm 6.0.2` 都装好了，实测 `dnf5 install tree / nano / htop` 全部成功，
现在 rpmdb 里有 167 个包。

三个关键点，缺一个 dnf 就用不了：

1. **rpmdb 是导入出来的**：rootfs 是 `cpio` 解包的，没有包数据库，dnf 会以为系统是空的，
   装任何东西都试图把 glibc 再装一遍 → 文件冲突。解决办法：
   `rpm --root=$R --ignorearch --justdb --nodeps --noscripts --force -i rpms/*.rpm`
   （`mk-rootfs.sh` 的 `[3/5] rpmdb` 步骤，161 个包，8MB 数据库）
2. **手机没网**：主机上跑 `build/scripts/host-share.py`
   （HTTP CONNECT 代理 `172.16.42.2:3128` + 时间服务 `:8080`），
   手机的 `/etc/dnf/dnf.conf` 里 `proxy=http://172.16.42.2:3128`。
   这样不需要动主机防火墙/做 NAT。
3. **时钟**：这块主板的 PMIC RTC 是坏的（`hwclock: No such device`，读出来 1970），
   开机时间是错的 → 所有 TLS 握手都报证书错误。`phone-time.service` 会从
   `http://172.16.42.2:8080/time` 拿时间并 `date -s`。

另外 `/etc/os-release` 里缺 `VERSION_ID=43`（这批 RPM 的 fedora-release 没写），
导致 dnf 的 `$releasever` 解析不出来、metalink 404；`mk-rootfs.sh` 已补上，
运行时也可以用 `/etc/dnf/vars/releasever` 兜底。

**主机重启后**记得重新起 helper：`python3 build/scripts/host-share.py`
（NM 的 `usbphone` 连接是持久的，不用重配）。

## 扩容（4G 镜像 → 128G）

镜像只做 4G（刷写快、体积小），开机时由 initramfs 在**挂载之前**把它长到 128G：

```
[init] grow: dev=/dev/sda31 cur=1048576 want=33554432
[init] grow: e2fsck start      rc=1     ← rc=1 表示“修好了错误”，正常
[init] grow: resize2fs 128G start  rc=0
[init] grow: now 33554432 blocks
```

为什么不能在线 `resize2fs`：内核直接拒绝

```
ext4_resize_begin:81: There are errors in the filesystem, so online resizing is not allowed
```

因为之前几次硬重启把超级块留成 `clean with errors`，而且 `debugfs` 打开时报
`Block bitmap checksum does not match bitmap`。所以必须**卸载状态下先 fsck 再扩容**，
这就是 init 里那段 `pmos_grow=128G` 逻辑（幂等：已经是 128G 就跳过）。

initramfs 里原来只有 busybox，没有 e2fsprogs，所以用
[build/scripts/fetch-initramfs-tools.sh](build/scripts/fetch-initramfs-tools.sh)
从 Alpine 3.24 拉 `e2fsck`/`resize2fs`/`dumpe2fs`（musl 版）。注意 Alpine 的
`libblkid` 还依赖 `libeconf.so.0`，漏了它工具会静默加载失败、扩容悄悄跳过
（第一次就是栽在这里）。

## GNOME（装了，会话能起，但屏幕是黑的）

- `dnf5 group install gnome-desktop` 已装：1127 个包，`gnome-shell` 49.10 / `mutter` 49.8 /
  `gdm` 49.4；`graphical.target` + GDM 自动登录 `k20p`（密码 `k20p`）。
- Wayland 会话确实是活的（`loginctl` 里 `Type=wayland`，GNOME Software/PackageKit 在跑），
  但显示器一直黑：mutter 报 `libEGL warning: egl: failed to create dri2 screen`，
  拿不到 GL renderer 就没法合成。

### GPU 起不来的链条（逐条排除过）

1. `a630_sqe.fw`、`a640_gmu.bin` 缺失 → 已放进 **initramfs**。
   （必须放 initramfs：msm/adreno 在内核启动早期就 probe，那时盘还没挂；
   这也是这版"chroot 启动"的副作用——内核线程的文件系统根仍是 initramfs。）
2. `a640_gmu.bin` 名字一开始搞成 `a630_gmu.bin`，内核要的是 a640 → 改对后
   `[drm] Loaded GMU firmware v2.0.261`。
3. zap shader：DTS 里 `gpu_mem` 预留区只有 `0x2000`（8 KiB），
   linux-firmware 的 `qcom/sm8150/a640_zap.mbn` 是 14 KiB → `-22 (EINVAL)`。
   换成 3.2 KiB 的 `a630_zap.mbn` 后不再报 zap 错误。
4. 现在卡在**电源域**：
   ```
   a6xx_rpmh_start: Unable to power on the GPU RSC
   adreno_load_gpu: Couldn't power up the GPU: -110
   qcom-rpmhpd 18200000.rsc:power-controller: sync_state() pending due to ad00000.clock-controller
   ```
   即 GPU_CC（`ad00000.clock-controller`）没起来，RPMH 电源域一直在等它。
   这是内核/DT 层的活（gpucc-sm8150 + interconnect + OPP），不是装包能解决的。

### 已编好，等手机接回来

远端 16 核机（sa1koro@2409:8a7c:…）上按上面的补丁编完了：

```
Image            29,934,080   (6.16.9-sm8150, 与现内核同版本号 → 模块路径不变)
DTB                  97,773   (含 goodix gt9886 节点)
modules             143 个 .ko
boot.img          16,228,352  → build/out/boot-fedora616-gt.img
```

装法（`build/scripts/install-kernel-phone.sh`）：scp 上去 → `dd of=/dev/sda28` →
替换 `/lib/modules/6.16.9-sm8150` → `depmod` → 重启。**不用进 fastboot**。

### 补丁内容（历史记录）

`build/transfer/raphael-gpu-touch.tar.zst`（59 KB）里是 `kernel.config` +
`sm8150-xiaomi-raphael.dts` + `build-gpu-touch.sh`，在 `~/raphael-build`
（放着 `linux-7.2.3.tar.xz`）里跑 `sh build-gpu-touch.sh` 即可。

1. **GPU**：`sync_state() pending due to ad00000.clock-controller` 里的 `ad00000`
   是 **camcc**（`clock-controller@ad00000`，相机时钟控制器）。它没有驱动
   （`# CONFIG_SM_CAMCC_8150 is not set`），而它 `power-domains = <&rpmhpd SM8150_MMCX>`，
   于是 rpmhpd 的 sync_state 永远 pending → `a6xx_rpmh_start` 打不开 GPU。
   打开 `CONFIG_SM_CAMCC_8150=y` 是直指根因的修法（gpucc/videocc 已经在树里且已启用，
   dispcc 节点没有 power-domains，不参与同步）。
2. **触摸**：downstream DTS 确认是 Goodix **gt9889/gt9886**，i2c19 0x5d，
   irq GPIO122（下降沿）、reset GPIO54、3.3V GPIO98、1.8V GPIO100。
   DTS 里加了 `touchscreen@5d` + 两个 gpio 控制的 fixed-regulator（`avdd28-supply`/`vddio-supply`），
   驱动侧只补了一个 compatible（`goodix,gt9886`），因为上游 `goodix.c` 的 of_match 表里没有它。

### 免 GPU 的用法

`gdm` 那套 Wayland 会话不依赖屏幕也能跑，想"看见"桌面可以走远程：
装 `gnome-remote-desktop`（RDP）或 `tigervnc-server`，从主机连 `172.16.42.1`。

## 还没做 / 可以继续的

- `getty@tty1` 仍然失败：PAM 栈缺失（authselect），装了 authselect 并跑 `authselect select sssd` 之类就能修；目前不影响 ssh。
- 内核还是 pmOS 的 6.16.9；7.2.3 主线内核还没在这个 rootfs 上验证过。
- 显示：帧缓冲/DRM 是起来的（`msmdrmfb`），但没有任何 UI（没装桌面），也没有输入设备。
- 想在主机重启后继续装包：先 `python3 build/scripts/host-share.py`。
- GNOME 的显示：要么继续攻 GPU 电源域（`ad00000.clock-controller` / gpucc-sm8150），
  要么先用 RDP/VNC 远程桌面。
- 重刷 4G 的 `rootfs.simg` 后，用带 `pmos_grow=128G` 的 boot 镜像启动一次即可重新长到 128G
  （现在的 `build/out/boot-fedora616.img` 已经默认带上）。
- 更“正规”的联网方式是把 NM 的 `usbphone` 改成 `ipv4.method shared`（主机自动开 DHCP+NAT），
  但那样手机要跑 DHCP 客户端；现在的代理方案不用 root 也能用。

## 2026-11-28 13:20 —— GPU / 触摸的进展与新的结论

### boot 分区不是 sda28

之前把 boot.img `dd` 到 `/dev/sda28` 一直"没生效"（重启后还是旧内核），真正的原因是：

| 设备 | 大小 | 说明 |
|---|---|---|
| `/dev/sda28` | 64 MiB | 也带 `ANDROID!` 魔数，是**诱饵**，写它不影响启动 |
| `/dev/sde49` | 128 MiB | **真正的 boot 分区**（和 `fastboot getvar partition-size:boot` 的 `0x8000000` 对上）|

验证方法：把上次 `fastboot flash boot` 的镜像和这两个分区的前 N 字节做 md5，只有 sde49 对上。
`build/scripts/install-kernel-phone.sh` 现在会自动扫描"带 ANDROID! 且 128 MiB"的分区。

### 面板驱动必须编进内核

第一版用**纯净 6.16.9 树**编，丢了 `panel-ss-ea8076-global.c`
（`CONFIG_DRM_PANEL_SS_EA8076_GLOBAL`）。后果不是"黑屏"，而是 **`/dev/dri` 整个不存在**：
DSI 面板没有驱动 → msm 的 component master 等不齐 → DRM 设备不注册 → mutter 连 EGL 都拿不到。
用他们原来那棵打好补丁的树重编后，`/sys/class/drm/card0-DSI-1` 出现了。

### GPU：camcc 修好了，但还差 GMU/RSC

- `CONFIG_SM_CAMCC_8150=y` 之后，`ad00000.clock-controller` 绑定上了（`driver -> camcc-sm8150`），
  之前那条 `rpmhpd sync_state() pending due to ad00000.clock-controller` 也没了。
- 但 GPU 仍然起不来：
  ```
  platform 2c6a000.gmu: [drm:a6xx_gmu_set_oob] *ERROR* Timeout waiting for GMU OOB set GPU_SET: 0x0
  platform 2c6a000.gmu: [drm:a6xx_rpmh_start] *ERROR* Unable to power on the GPU RSC
  msm_dpu: [drm:adreno_load_gpu] *ERROR* Couldn't power up the GPU: -22
  ```
- genpd 里 `gpu_cx_gdsc` / `gpu_gx_gdsc` 都是 `off-0, 0 users` —— GMU 从没被上电，
  OOB 握手自然超时。下一步要查的是 gpucc 的 GDSC 注册与 adreno 的 `power-domain-names = "cx","gx"`
  是否匹配，以及 `a6xx_rpmh_start` 用的 RPMh 资源在 DT 里有没有正确描述。

### 触摸：能绑定，但 I2C 上没人应答

- `Goodix-TS 2-005d` 绑定成功；regulator 名改成大写 `AVDD28-supply` / `VDDIO-supply` 后
  不再报 "supply AVDD28 not found"。
- 但是：
  ```
  Goodix-TS 2-005d: Error reading 1 bytes from 0x8140: -6
  Goodix-TS 2-005d: I2C communication failure: -6
  ```
  `i2cdetect -y 2`（i2c19 = `geniqup@cc0000/i2c@c88000`）**全空**，0x5d 不应答；
  手动把 GPIO 98/100 拉高、GPIO 54 释放复位后依然不应答。bus 0/1/2 都扫过，没有 0x5d。
- 所以要么供电/复位映射不对，要么触摸根本不在主线的 i2c19 上（下游 DTS 的 `i2c19` 编号
  可能对应另一路 QUP）。需要拿一份原厂 DTB 或原理图来对。

### 现在的稳定状态

- 内核：6.16.9-sm8150（远端 16 核机编译，含 EA8076 面板驱动、camcc、Goodix GT9886）
- 显示：DRM 设备在（card0 + DSI-1 connected），但 GNOME 仍然拿不到 GL renderer
- 网络/ssh/dnf：正常

## 2026-11-28 13:35 —— 触摸：驱动通了，数据还是错的

### 找到了让触摸芯片应答的三个条件

1. **供电要常开**：`ts_3v3`（gpio98）、`ts_1v8`（gpio100）两个 `regulator-fixed` 加
   `regulator-always-on`，否则只有 probe 那一下上电，失败后立刻断电。
2. **复位要拉高**：gpio54 上电后必须释放（高）。之前手动 `gpioset` 一直没生效，
   是因为 libgpiod v2 没有 `-m` 选项，命令其实报错了（被 `2>/dev/null` 吞了）。
3. **关键的一步：gpio54 / gpio122 要配 pinctrl 上拉**。下游 DTS 里有：

   ```
   tp_active: tp_active {
       pins = "gpio122", "gpio54";
       function = "gpio";
       drive-strength = <16>;
       bias-pull-up;
   };
   ```

   我们的触摸节点没有引用它（`pinctrl-0 = <&tp_active>`），引脚是悬空的，
   地址选择/复位电平都不对，芯片永远不应答。补上之后：

   ```
   Goodix-TS 2-005d: ID , version: ffff
   Goodix-TS 2-005d: Invalid config (1079, 2339, 0), using defaults
   input: Goodix Capacitive TouchScreen as /dev/input/event3
   i2cdetect -y 2 → 0x5d (UU)
   ```

   `libinput debug-events --device /dev/input/event3` 能看到 TOUCH_DOWN/MOTION/UP 事件流了。

### 还差什么

事件有了，但**坐标是乱的**：X 恒为 0，Y 是几千的随机值；芯片 ID 读出来是空的、版本 `0xffff`。
直接 `i2ctransfer -f` 读寄存器也不对：

```
0x8047: 0xf0 0x00 0x00 0x02 0x5e 0xff 0xff ...
0x8140: 0x00 0x00 0x04 0x78 ...      (GT9xx 这里应该是 ASCII "9886")
```

说明 GT9886 **不是**主线的 GT9xx 协议：它需要厂商驱动先下载固件/配置
（下游 DTS 里就是 `goodix,cfg-name = "goodix_gt9886_cfg_f11.bin"`、`fw-name = "goodix_gt9886_fw_f11.bin"`，
用的是 `CONFIG_TOUCHSCREEN_GOODIX_GTX8` 那套 vendor 驱动）。芯片现在很可能停在 bootloader 模式，
所以 ACK 地址但寄存器全是垃圾。

### 下一步（触摸真能用需要）

- 拿到 `goodix_gt9886_fw_f11.bin` / `goodix_gt9886_cfg_f11.bin`（MIUI 的 `/vendor/firmware`，
  或设备树的 kernel 仓库里常带），
- 再把 vendor 的 `goodix_ts` 驱动（`gtx8` 那套）移植到 6.16，或者写个只做"上传固件 +
  读 0x814E 报文"的小驱动。

## 2026-11-28 13:50 —— 触摸搞定（厂商 GT9886 驱动）

主线的 goodix 驱动对 GT9886 无效（芯片不在 GT9xx 协议上，读出来全是垃圾）。
pmOS 那边用的是厂商驱动 + 固件，这次把它移到 6.16 上：

- 驱动源码：`degdag-mohamed/linux`（pmOS raphael 内核）的
  `drivers/input/touchscreen/goodix_driver_gt9886/`，13 个文件
- 固件：pmOS 的 `device/testing/firmware-xiaomi-raphael`（touchscreen 子包），
  源仓库 `dabao1955/pmos_firmware_xiaomi_raphael`
  - `goodix_gt9886_fw_f11.bin` (88 KB)、`goodix_gt9886_cfg_f11.bin` (1.8 KB)

移植到 6.16 的改动（`build/scripts/fetch-gtx8-driver.sh` 可一键重现）：

| 问题 | 处理 |
|---|---|
| `asm/unaligned.h` 不存在 | 换 `linux/unaligned.h` |
| `strlcpy` 已删除 | 换 `strscpy` |
| `bin_attribute` 回调签名变了 | 加 `const` |
| `platform_driver.remove` 改 `void` | 改签名、去掉 `return 0` |
| `drm/msm_drm_notify.h` / `backlight_register_notifier` 主线没有 | `#ifdef CONFIG_DRM` → 自己的宏，整段裁掉 |
| 多文件驱动 | 合成一个 `goodix_gtx8.o` |

DTS 换成厂商绑定（`compatible = "goodix,gt9889"`、`goodix,reset-gpio/irq-gpio/vdd-gpio/avdd-gpio`、
`goodix,cfg-name`…），**去掉**之前的 `regulator-fixed`（GPIO 98/100 由驱动自己管），
`pinctrl-0 = <&tp_active>` 保留（gpio54/122 上拉是必需的）。
固件放进 **initramfs**（驱动内建，启动早期就 probe）。

结果：`input: goodix_ts as /devices/platform/goodix_ts.0/input/input2`，触摸可用。

### GPU：仍然卡在 GMU

DRM/显示正常（`card0` + `DSI-1 connected`），但 Adreno 640 起不来：

```
[drm] Loaded GMU firmware v2.0.261
a6xx_gmu_set_oob: Timeout waiting for GMU OOB set GPU_SET: 0x0
a6xx_rpmh_start: Unable to power on the GPU RSC
adreno_load_gpu: Couldn't power up the GPU: -22
```

已排除/确认的：

- camcc 已绑定（`CONFIG_SM_CAMCC_8150=y`），`rpmhpd sync_state pending` 消失了
- zap shader 体积问题已解决（`gpu_mem` 只有 8 KiB，用 3.2 KiB 的 a630_zap）
- `gpu_cx_gdsc` / `gpu_gx_gdsc` 始终 `off / 0 users`，GMU 的 cx/gx 电源域没被真正打开
- GPU 的 `vdd`/`vddcx` 是 dummy regulator（DT 里没有 supply），OPP 表也没注册出来
  （`/sys/bus/platform/devices/2c00000.gpu/opp` 不存在）

结论：sm8150 的 a640 在主线 6.16 上的 GMU 上电链路还不完整（pmOS 自己也是用厂商内核跑 GPU）。
GNOME 能起但 mutter 报 `egl: failed to create dri2 screen`，即没有 GL 加速。

## 2026-11-28 14:00 —— GPU 供电/OPP 实验结论

按"补供电 + OPP"的思路逐项验证，结论是这两个都不是瓶颈：

1. **OPP 已经正常**：GPU 的 devfreq 设备 `2c00000.gpu` 有频率表
   `257/345/427/499/585 MHz`（675 MHz 被 speed-bin `0x3` 过滤掉了，符合预期）。
   `/sys/class/devfreq/2c00000.gpu/available_frequencies` 不是空的，所以不是 OPP 表没注册。
2. **GDSC 能上电**：用 `echo on > /sys/bus/platform/devices/2c6a000.gmu/power/control`
   强制 GMU 设备 runtime resume 后，`gpu_cx_gdsc` 立刻变成 `on` —— 说明 gpucc 的
   GDSC 和供电通路是好的。
3. **把 GMU 常开也救不了**：给 `a6xx_gmu_init()` 打补丁，在 `pm_runtime_enable()`
   后加 `pm_runtime_get_sync(gmu->dev)`（保持 GMU 一直上电），重新编译刷机，
   结果不变：
   ```
   gpu hw init failed: -22
   a6xx_gmu_set_oob: Timeout waiting for GMU OOB set GPU_SET: 0x0
   a6xx_rpmh_start: Unable to power on the GPU RSC
   ```
   即 GMU 的固件能加载（v2.0.261）但 CM3 不执行/不响应 OOB，GPU 自己的 RSC 也起不来。

结论：不是供电和 OPP，而是 **主线 6.16 对 sm8150 + a640 的 GMU/RSC 初始化不完整**。
pmOS 自己跑 GPU 用的是厂商内核（kgsl，`linux-xiaomi-raphael` 6.5 vendor），不走主线 msm。

要继续攻 GPU，可选：

- 换/pmOS 补丁过的内核版本（例如把 pmOS 的 a6xx 补丁比对过来）
- 或者放弃主线 GPU，用厂商内核 + kgsl（但那样就没有 /dev/dri 和 GNOME）
- 或者接受软件渲染

## 2026-11-28 14:20 —— GPU 起来了！zap shader 是关键

真正的根因是 **zap shader**：

- DTS 里 `gpu_mem` 预留区只有 `0x2000`（8 KiB），而设备真正的 `a640_zap.mbn` 是 **14,256 字节**，
  塞不进去。之前只能拿 3.2 KiB 的 `a630_zap.mbn` 顶替——PIL 能加载，但 GPU 的 secure 上下文
  是错的，GMU 起来后 OOB/RSC 全部失败（`a6xx_gmu_set_oob` 超时、`Unable to power on the GPU RSC`）。
- 把 `gpu_mem` 扩到 `0x4000`（16 KiB），换上 **stock 的 a640_zap.mbn（14,256 B，
  来自 pmOS `firmware-xiaomi-raphael` 的 touchscreen/adreno 源仓库）** 之后：
  ```
  gnome-shell: Added device '/dev/dri/card0' (msm) using atomic mode setting.
  gnome-shell: Created gbm renderer for '/dev/dri/card0'
  gnome-shell: Obtained a high priority EGL context
  dmesg GPU 错误数: 0
  devfreq 2c00000.gpu: 257 MHz ⇄ 585 MHz 正常切换
  ```

### 踩坑记录（重要）

同样来自 Xiaomi 固件的 **`a630_sqe.fw`（31,980 B）不能用**：换上去之后系统能起网，
但 sshd/acm 全不工作，只能 fastboot 救回来。**必须用 linux-firmware 的
`a630_sqe.fw`（34,188 B）**。`a640_gmu.bin` 两边是同一个文件（37,680 B，md5 一致）。

所以最终固件组合是：

| 文件 | 来源 | 大小 |
|---|---|---|
| `qcom/a630_sqe.fw` | linux-firmware | 34,188 |
| `qcom/a640_gmu.bin` | 通用（两边一致）| 37,680 |
| `qcom/a640_zap.mbn` | stock / pmOS firmware 包 | 14,256 |
| `qcom/sm8150/xiaomi/raphael/a640_zap.mbn` | 同上 | 14,256 |
| `lib/firmware/goodix_gt9886_*_f11.bin` | pmOS firmware 包 | 88K / 1.8K |

外加 DTS：`gpu_mem` = `0x4000`。

## 2026-11-28 14:35 —— WiFi / BT 进展

### 已做

- WCN3990 固件放进手机 rootfs 的 `/lib/firmware`（不是 initramfs，wifi/bt 是启动后才加载的）：
  - `ath10k/WCN3990/hw1.0/wlanmdsp.mbn`（4 MB，与 pmOS firmware 包里的同一个文件，md5 一致）
  - `ath10k/WCN3990/hw1.0/{firmware-5.bin,board-2.bin}`
  - `qca/{crbtfw21.tlv,crnv21.bin}` + `qca/raphael/crnv21.bin`
  - `qcom/sm8150/xiaomi/raphael/wlanmdsp.mbn`
- DTS 补上 WiFi 缺的那一路供电：`vdd-3.3-ch1-supply = <&vreg_l10c_3p3>`
  （之前只有 ch0，驱动报 `supply vdd-3.3-ch1 not found, using dummy regulator`）。
  现在 regulator_summary 里能看到 `18800000.wifi-vdd-3.3-ch1 -> ldo10` 了。
- `build/scripts/fetch-firmware-wlan-bt.sh` 一键装固件。

### 还卡着

- `ath10k_snoc` 能绑定 `18800000.wifi`，但没有出现 `wlan0`/phy，probe 之后没有任何日志
  （连 `failed to probe firmware` 都没有）。下一步要抓 QMI/WCSS 握手（`qmi.c`）和
  `wifi` 节点用到的 `aoss_qmp`/`qdss` 时钟。
- 蓝牙还没有 DT 节点：pmOS 的 raphael DTS 里是
  ```
  &uart13 { status="okay"; ... bluetooth { compatible="qcom,wcn3998-bt";
              vddio/vddxo/vddrf/vddch0-supply; max-speed=<3200000>;
              firmware-name="raphael/crnv21.bin"; }; };
  ```
  我们的 DTS 只有 `&wifi`，没有 uart13/bluetooth，也没有 `qup_uart13` 的 pinctrl。

## 2026-11-28 15:00 —— 蓝牙：固件下载成功（抄 pmOS DTS 的 uart13）

关键点：6.16.9 的 `sm8150.dtsi` 把 QUP2 SE3（`0xc8c000`）建模成 `i2c13`/`spi13`，
而 pmOS 的 `sm8150.dtsi` 里是 `uart13: serial@c8c000`（还带 `qup_uart13_default`）。
照 pmOS 抄过来之后：

```dts
&qupv3_id_2 {
	/delete-node/ i2c@c8c000;
	/delete-node/ spi@c8c000;

	uart13: serial@c8c000 { ... bluetooth { compatible = "qcom,wcn3998-bt"; ... }; };
};
```

启动日志：

```
Bluetooth: hci0: QCA Product ID   :0x0000000a
Bluetooth: hci0: QCA SOC Version  :0x40010224
Bluetooth: hci0: QCA ROM Version  :0x00001001
Bluetooth: hci0: QCA Downloading qca/crbtfw01.tlv
Bluetooth: hci0: QCA Downloading qca/raphael/crnv21.bin
Bluetooth: hci0: QCA setup on UART is completed      ← 固件下载完成
```

注意：这颗芯片的 ROM 版本是 `0x01`，所以要 `qca/crbtfw01.tlv`（linux-firmware 只有
`crbtfw21/32`，所以用 `crbtfw21.tlv` 复制成 `crbtfw01.tlv`；NVM 用 DT 里的
`firmware-name = "raphael/crnv21.bin"` → 需要 `qca/raphael/crnv21.bin`）。

### 还没完

- `hci0` 已注册，但 `bluetoothctl`/`btmgmt` 里 `Index list with 0 items`（控制器没出现在
  mgmt 列表里）。需要先把控制器 power on（`hciconfig hci0 up` 或 btmgmt），
  而 `bluez-deprecated` 这个包在当前代理下下载失败（`All mirrors were tried`）。
- WiFi 仍然没有 phy：`ath10k_snoc` 绑定 `18800000.wifi` 后就没了下文（没有任何日志）。

## 2026-11-28 15:30 —— 熄屏不亮：display PLL 锁不上（已定位）

用户报告：**熄屏后屏幕再也亮不起来，系统还活着，电源键没反应**。

抓到的内核栈（`msm_mdss_enable` 路径）：

```
disp_cc_pll1 failed to enable!
WARNING at drivers/clk/qcom/clk-alpha-pll.c:406 wait_for_pll
  clk_trion_pll_enable
  alpha_pll_trion_prepare
  clk_bulk_prepare
  msm_mdss_enable
  mdss_runtime_resume
  dsi_phy_enable_resource → msm_dsi_phy_enable → dsi_mgr_bridge_pre_enable
```

即：**显示时钟 PLL（`disp_cc_pll1`，由 `dispcc-sm8250.c` 提供，SM8150 走它的特例分支）在
MDSS 重新上电时锁不上**。之后 MDSS 的 runtime PM 停在 `error`，DPU 编码器起不来
（`enc33 intf1 ctl start interrupt wait failed` / `frame done timeout`），面板就永远黑。

这是“熄屏不亮”的根因，不是面板驱动的 prepare/unprepare 问题。

### 已做的规避

按 Arch 移植仓库的做法（他们文档里明确写了要 mask suspend）：

```
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
gsettings set org.gnome.desktop.session idle-delay 0
gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing
gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type nothing
```

让屏幕不再自动熄、系统也不进 suspend，从而绕开 PLL 重新上电这条路径。

### 真正修复的思路（待做）

- `dispcc-sm8250.c` 里 SM8150 用的是 `clk_alpha_pll_trion_ops`；PLL 在 disable 之后
  再 enable 时没有重新写 L 值/配置，`wait_for_pll` 等锁超时。
- 要么在 `disp_cc_pll1/clk_trion_pll_enable` 路径里补一次配置重写，
  要么把 `disp_cc_pll1` 标成 critical（不随 MDSS runtime suspend 关闭）。

## 2026-11-28 15:45 —— WiFi 的真因：要先让 modem 起来 + tqftpserv

从 Arch 移植仓库（Winter21c/archlinux-xiaomi-raphael，以及它依赖的
`GengWei1997/kernel-deb` v7.2 固件包）里挖到了关键信息，他们的 raphael DTS 注释写着：

> The WLAN/BT firmware (wlanmdsp.mbn) is fetched and started by the **modem processor**,
> so the modem has to run for WiFi to work … **tqftpserv** resolves the modem's file requests
> relative to this firmware-name.

也就是这台机器的 WCN3990 固件不是 AP 直接加载的，而是 **modem（MPSS）通过 QRTR 上的
TFTP 向主机要 `wlanmdsp.mbn`**，主机侧要跑 `tqftpserv` 这个守护进程。modem 不起来，
ath10k 的 QMI 握手就永远等不到 WCSS ready —— 这正好解释了我们看到的“probe 完就没下文、
没有 wlan0、也没有任何报错”。

### 已做

1. 从 pmOS firmware 仓库取了 `modem.mbn`（77 MB），装到
   `/lib/firmware/qcom/sm8150/xiaomi/raphael/modem.mbn`（DT 里的路径）。
2. 从 `GengWei1997/kernel-deb` v7.2 的 `firmware-xiaomi-raphael.deb` 里取了设备专属 WiFi 固件：
   - `ath10k/WCN3990/hw1.0/board-2.bin`（867 KB，和 linux-firmware 的 893 KB 不是同一份）
   - `ath10k/WCN3990/hw1.0/wlanmdsp.mbn`（3.7 MB，linux-firmware 的是 4.0 MB 的另一版）
   - `firmware-5.bin` 两边一致（60 字节的 QCA-ATH10K 头）
3. 手动启动 modem 成功：
   ```
   remoteproc remoteproc0: powering up modem
   remoteproc remoteproc0: Booting fw image qcom/sm8150/xiaomi/raphael/modem.mbn, size 77447296
   remoteproc remoteproc0: remote processor modem is now up
   ```

### 还差

`tqftpserv`（meson 工程，依赖 libqrtr + libzstd）。装好并跑起来后，modem 才能取到
`wlanmdsp.mbn` 并启动 WCSS，ath10k 才会出现 `wlan0`。

## 2026-11-28 16:30 —— 换 GengWei 7.3 内核后：WiFi / BT / GPU 全部工作

6.16.9 上 modem 的 AP↔MSS 传输层不完整，modem 起不来 → WiFi/基带都无从谈起。
直接换成 Arch 移植仓库所用的 **GengWei1997/kernel-deb v7.3**（`7.3.0-rc5-sm8150`）：

- 他们的 `vmlinuz` 是 EFI zboot，用 `scripts/extract-vmlinux` 取回裸 `Image` 再 gzip；
- 用他们的 `sm8150-xiaomi-raphael.dtb`；
- initramfs / rootfs 仍用我们自己的。

**WiFi 需要三件东西同时在**（这也是之前一直不通的原因）：

1. **rmtfs** — 把手机上的 `modemst1/modemst2/fsc/fsg` 分区通过 QMI 喂给 modem，
   没有它 `modem.mbn` 起不来（Arch 文档里也是这么写的）。用 musl 静态交叉编译
   （`.work/xc/rmtfs-static`，`-P` 走 `/dev/disk/by-partlabel`）。
2. **tqftpserv** — modem 通过 QRTR/TFTP 取文件（`wlanmdsp.mbn`、mcfg 等）。
   同样 musl 静态编译（`.work/xc/tqftpserv-static`）。
3. **modem-start** — 按顺序：等 rmtfs/tqftpserv 就绪 → 启动 modem → 等 45s →
   `modprobe ath10k_snoc`。

结果：

```
$ uname -r
7.3.0-rc5-sm8150-gc033da1fc4fe

gpu : /dev/dri/{card0,renderD128}, EGL context ✓, a640_gmu 加载错误 0 次
wifi: wlan0 + phy0, iw scan 能扫到:
      XiaShanyun-2.4G / ZTE-A56C60 / XiaShanyun-5G / Second Floor
bt  : hci0
modem: running
svc : rmtfs / tqftpserv / modem-start 全部 active
```

### 固件补齐

GengWei 的 `firmware-xiaomi-raphael.deb` 里有一套完整固件（103 MB），装到
`/lib/firmware/qcom/sm8150/Xiaomi/raphael/`（注意大写 `Xiaomi`，他们的内核用这个路径），
外加 `qcom/a640_gmu.bin` + `qcom/a630_sqe.fw`（GPU 要这两个）。

### 还没做

- modem 会请求 `modem_pr/mcfg/configs/mcfg_hw/mbn_hw.dig` 等 mcfg 文件，目前 404
  （不影响 WiFi，但基带可能要）。
- rootfs 升级到 Fedora 44。

## 2026-11-28 16:50 —— 电池/充电显示修好，dnf 也通了

### 电池 + 充电状态（已可显示）

内核自带 `qcom-battery` 和 `pm8150b-charger`，数据一直都在：

```
capacity 92%   status Charging   voltage 4.11V   current 55mA   temp 36C
charger: online=1 status=Charging type=USB current_max=500mA current_now=197mA
```

之前 GNOME 看不到电量是因为 **upower 起不来**：发行版的 unit 是 `Type=dbus` +
`ProtectSystem=strict` 那一套，在这套 chroot 启动的 rootfs 上直接以 217 退出。
用 `/etc/systemd/system/upower.service` 覆盖成简单的 `Type=simple` 之后正常：

```
state: charging  percentage: 92%  energy-full: 17.6 Wh
```

### dnf 之前挂掉的真正原因（顺带修了）

`build/scripts/host-share.py` 的代理在收到空请求行时会 `IndexError` 崩掉，
于是 dnf 的下载全部失败（“All mirrors were tried”）。给它加了长度判断后：

```
proxy: 200
dnf5 install gcc  →  99.7 MiB  64.3 MiB/s  ✓
```

### 蓝牙

7.3 内核上蓝牙固件下载是成功的：

```
hci0: QCA Downloading qca/crbtfw21.tlv
hci0: QCA Downloading qca/crnv21.bin
hci0: QCA setup on UART is completed
```

但 mgmt 层里没有控制器（`btmgmt -i 0 info` → `Invalid Index`、`bluetoothctl` 看不到），
所以还连不了设备 —— 下一步查 hci_register_dev/mgmt 注册。

### Fedora 45

`dnf5 system-upgrade download --releasever=45` 已经在后台跑（仓库已加载完，正在下包）。
下完后 `dnf5 system-upgrade reboot` 进入离线升级。

## 2026-11-28 17:20 —— 升级到 Fedora 45 ✓

用 `dnf5 system-upgrade download --releasever=45 --allowerasing` 下好事务
（1262 个包，460 MB 缓存），`dnf5 -y offline reboot` 离线执行，重启后：

```
NAME="Fedora Linux"
VERSION="45 (Forty Five)"
RELEASE_TYPE=stable
kernel 7.3.0-rc5-sm8150-gc033da1fc4fe
```

升级后核对：

| 项目 | 状态 |
|---|---|
| GPU | ✅ /dev/dri/{card0,renderD128}，mutter 拿到 EGL context |
| 电池/充电 | ✅ upower active，95% charging |
| 蓝牙 | ✅ hci0（mgmt 注册问题仍在）|
| modem | ✅ running |
| 服务 | ✅ rmtfs / tqftpserv / modem-start / upower |
| WiFi | ⚠️ 升级后 ath10k 绑上了但没出 phy，需要重试 |

注：用户提供的 `Fedora-Workstation-Live-45-1.4.aarch64.iso` 里 **没有 RPM 包**
（只有 LiveOS/squashfs.img），不能当包源用；升级走的是 dnf 在线事务。
该 ISO 可作为“全新 F45 rootfs”的备用来源（unsquashfs 提取）。

## 2026-11-28 17:32 —— WiFi 修好，蓝牙定位到 hci_register_dev

### WiFi（F45 上已恢复）

升级后 ath10k 没绑上。把 `modem-start.sh` 改成：

1. 等 `rmtfs`/`tqftpserv` 都 active；
2. 启动 modem；
3. 等 45 秒（modem 取固件 + 拉起 WCSS）；
4. `modprobe ath10k_snoc`，然后**最多 10 次**检查 `/sys/class/ieee80211/phy0`，
   没有就 `unbind`/`bind` 重来。

结果（F45 + 7.3 内核）：

```
phy0 ✓   wlan0 ✓ (5e:fd:1d:57:c3:02)
```

脚本已收进 `build/scripts/phone/modem-start.sh`。

### 蓝牙：hci0 建出来了但注册没完成

```
hciconfig -a
  hci0: Type: Primary  Bus: UART
        BD Address: 39:90:21:64:07:00
        ACL MTU: 0:0  SCO MTU: 0:0
        DOWN RAW
        RX bytes:354 acl:0 sco:0 events:50 errors:0
        TX bytes:186171 acl:0 sco:0 commands:756 errors:0     ← QCA 固件下载跑完了

hciconfig hci0 up  → Can't init device hci0: Operation not supported (95)
btmgmt info        → Index list with 0 items
```

即：**HCI 设备在 sysfs 里、QCA 协议跑完了、也能收发 HCI 命令（756 条），
但 `hci_dev_open()` 返回 `-EOPNOTSUPP`，mgmt 索引里也没有它**。
两者是同一个根因：`hci_register_dev()` 走到一半（device_add 之后）失败，
设备留在半注册状态。

对比过他们 7.3 内核的 `net/bluetooth/hci_core.c`，与主线 7.2.3 的 diff 只有 348 行、
`hci_register_dev`/`mgmt_index_added` 部分完全一致 —— 所以问题不在蓝牙核心代码，
更可能是 **hci_uart_qca 的 open 回调**或某个 quirk 让 `hci_dev_do_open` 直接返回
EOPNOTSUPP。下一步查 `drivers/bluetooth/hci_qca.c` 的 `qca_open`/`qca_setup` 返回值。

## 2026-11-28 17:44 —— 手机卡顿/提权/GNOME 重启的真因：fastrpc 死循环

现象：手机一直弹“要提权”的框、跑一会儿 GNOME 就重启。

根因：**SLPI(17300000)/ADSP(2400000) 两个 remoteproc 没有固件**，它们 glink-edge
下的 `qcom,fastrpc` 子设备 probe 失败后不断重试：

```
qcom,fastrpc ...: probe with driver qcom,fastrpc failed with error -22
qcom_scm firmware:scm: Assign memory protection call failed -22
```

以 ~1300 行/秒 的速度刷 dmesg/journal：

- load average 7.7
- journald 涨到 **3 GB**
- gnome-shell 被拖死、反复重启 → 看起来就是“一直提权 + GNOME 重启”

修复（两步）：

1. 把 GengWei 的 DTB 反编译，给 `remoteproc@17300000`(SLPI) 和 `remoteproc@2400000`(ADSP)
   加 `status = "disabled"`，重编 DTB、重打包 boot.img 刷入；
2. journald 限制 `SystemMaxUse=200M`。

结果：

```
fastrpc 日志: 232308 行/3分钟  →  11 行
load average: 7.7              →  1.4
journal:      3 GB             →  174 MB
gnome-shell:  崩溃重启         →  正常运行
```

补丁后的 DTB 存在 `build/out/sm8150-xiaomi-raphael-dspoff.dtb`。

## 2026-11-28 17:54 —— 基带/WiFi 全自动，无需手动

干净重启后不碰任何命令，状态如下：

```
modem: running                                  （remoteproc0 由 modem-start 拉起）
svc  : rmtfs active · tqftpserv active · upower active · modem-start active
phy  : phy8                                     （ath10k 由 modem-start 加载、带重试）
nm   : qrtr0 gsm connected: China Telecom       （ModemManager + NM 自动注册并连上数据）
       wld0  wifi（设备就绪，等选网）
load : 0.59 0.39 0.16
```

也就是说：**开机后不需要任何手动操作**，基带（数据已连上电信）、WiFi 设备、蓝牙设备都自动就位。

自启清单（都在 systemd）：

| unit | 作用 |
|---|---|
| `rmtfs.service` | modem EFS（modemst1/2、fsc、fsg） |
| `tqftpserv.service` | modem 通过 QRTR/TFTP 取固件 |
| `modem-start.service` | 等 helpers → 启 modem → 45s → 加载 ath10k（最多重试 10 轮）|
| `upower.service` | 电量/充电显示（覆盖了发行版 unit）|

## 2026-11-28 18:00 —— WiFi 掉线/抽风的两处调整

1. **关闭省电**（ath10k 掉线的经典原因）：

```
/etc/NetworkManager/conf.d/wifi-powersave-off.conf: wifi.powersave = 2
iw dev wld0 set power_save off   →  Power save: off
```

2. **监管域从 00(world) 改成 CN**：原来只有 2.4G 的 2402-2472 且 5G 不可用，
   5G 网络（XiaShanyun-5G）要么连不上要么掉。

```
iw reg set CN  → country CN: DFS-FCC
/etc/systemd/system/wifi-regdom.service（开机执行 iw reg set CN）
```

## 2026-11-28 18:01 —— 蓝牙 still blocked

`hci0` 引导时 QCA 固件下载完成（`QCA setup on UART is completed`），但设备只有
`device/power/reset/rfkill0/uevent`，缺 `name/address/features`，且
`hciconfig hci0 up` → `-EOPNOTSUPP`、mgmt 索引为空 —— 需要在 `hci_qca.c` 的
`qca_open`/`qca_setup` 上做修改（下一步）。

## 2026-11-28 18:18 —— WiFi 彻底通了（5GHz + 上网）

之前 “连不上/会掉” 的三处根因都修掉了：

1. **省电**：`wifi.powersave=2` + `iw dev wld0 set power_save off`
2. **监管域**：`country 00 (world)` → `CN`（否则 5GHz 不可用）；`wifi-regdom.service` 开机执行
3. **随机 MAC**：GengWei DTB 的 wifi 节点没有 `mac-address`，ath10k 报
   `invalid MAC address; choosing random`，每次开机 MAC 都变。
   用 NM 的 `wifi.cloned-mac-address=stable` 固定下来。

实测连 XiaShanyun-5G：

```
nmcli dev wifi connect "XiaShanyun-5G" password ...
→ 成功激活
iw dev wld0 link: SSID XiaShanyun-5G, freq 5745 (ch149), signal -73dBm
wld0: 192.168.2.106/24, default via 192.168.2.1
ping 192.168.2.1  0% loss
ping 223.5.5.5    0% loss (32ms)      ← 能上外网
连接已保存（XiaShanyun-5G: 802-11-wireless），开机会自动连
dmesg: authenticate → authenticated → associate (status=0) 全部干净
```

## 待办

- 蓝牙：等 16 核机把 7.3 源码传完 → 编译 → 改 `hci_qca.c`（`qca_open`/`qca_setup`）
- 彻底固定 MAC：给 DTB 的 wifi 节点加 `mac-address`
- 语音通话：需要音频（ADSP/SLPI 目前被禁用来止 fastrpc 刷屏）

## 2026-11-28 20:05 —— 发行版内核的官方编译方式（从 CI 工作流确认）

`GengWei1997/kernel-deb` tag `kernel-v7.3` 里带完整 CI 工作流
（`.github/workflows/编译kernel.yml`，已存到 `docs/build/kernel-ci.yml`）：

| 项 | 值 |
|---|---|
| Runner | **ubuntu-24.04-arm（原生 aarch64）** |
| 编译器 | **LLVM 23**（apt.llvm.org 的 llvm.sh 23）+ ccache |
| 依赖 | build-essential gcc-aarch64-linux-gnu bc flex bison 7zip kmod cpio libssl-dev libelf-dev libdw-dev … |
| 源码 | `git clone GengWei1997/linux --branch raphael-<ver> --depth 1`（**带 .git**）|
| 配置 | `cp raphael.config arch/arm64/configs/ && make defconfig raphael.config` |
| 构建 | `make ARCH=arm64 LLVM=-23 CC="ccache clang-23" HOSTCC="ccache clang-23" deb-pkg` |
| 产物 | vmlinuz 是 **EFI zboot**（不是裸 Image），配 U-Boot + systemd-boot 引导 |

所以：

- 版本号 `-gc033da1fc4fe` 来自 git describe；
- Image 大小 28 MB 是 zboot 里 `Image.gz` 解出来的；
- 我们复现时用 clang + LTO 编出的裸 `Image`（42 MB）放进 Android boot.img 仍然不启动 ——
  **他们的内核是为 EFI/zboot 引导链构建的**，我们的机器走 ABL + boot.img（裸 Image），
  差异可能就在 zboot 的打包方式（`CONFIG_EFI_ZBOOT`）或 appended-DTB 的处理上。

手机已用 fastboot 刷回已验证可用的 `boot-gk73-dspoff.img`，恢复正常。

## 2026-11-28 22:15 —— 基带重大进展：modem 被识别 + 声卡出现 + 拨号请求可达

### 1. modem 固件必须用本机的

之前用 GengWei deb 里的 `modem.mbn`，modem 起来后不断崩溃（`fatal error without message` ×10），
QMI/QRTR 从不出现，ModemManager 看不到设备。

改用**本机 modem 分区**的固件后解决：

```bash
mount -o ro /dev/disk/by-partlabel/modem /mnt/modem      # FAT32，含 image/modem.mdt + modem.bXX
pil-squasher /tmp/modem-own.mbn /mnt/modem/image/modem.mdt   # 分片合成单文件（musl 静态交叉编译）
cp /tmp/modem-own.mbn /lib/firmware/qcom/sm8150/Xiaomi/raphael/modem.mbn
```

结果：

```
mmcli -L → /org/freedesktop/ModemManager1/Modem/0 [QUALCOMM INCORPORATED]
state: connected   access tech: lte   signal 52%   registration: home
packet service: attached    voice: emergency only: no
```

### 2. 音频：DSP 全部启用但 fastrpc 不再刷屏

之前为了止住 fastrpc 死循环（232,308 行/3 分钟），把整个 ADSP/SLPI 在 DTB 里禁用了，
代价是**没有音频**。

正确做法（已刷入 `build/out/raphael73-audio.dtb`）：**保留 DSP，只禁用 fastrpc 子节点**
（在 `compatible = "qcom,fastrpc"` 后加 `status = "disabled"`）。

```bash
rproc: slpi running · modem running · cdsp running · adsp running
fastrpc 日志: 2 行（之前 232k 行）
/proc/asound/cards: 0 [Raphael]: sm8150_raphael - Raphael   ← 声卡出来了
slimbus: 2 个设备
load: 1.57
```

### 3. 拨号：请求可达，但状态不前进

```
mmcli -m 0 --voice-create-call="number=008617771662570"
→ Successfully created new call: /org/freedesktop/ModemManager1/Call/0
mmcli -m 0 --voice-list-calls → Call/0 outgoing (unknown)
mmcli -m 0 --voice-hangup-all → QMI protocol error (90): IncompatibleState
```

即：呼叫对象建出来了，但 **modem 不上报呼叫状态**（无 dialing/ringing/active），
挂断还被拒（IncompatibleState）——说明 modem 的 **voice 服务并未真正工作**。

可能原因：本机固件的 voice 配置（mcfg/voice NV）不完整、或 SIM 未开通语音、
或 QMI voice 服务需要单独启用。下一步应在 QMI 层面抓 `QMI_VOICE` 请求/指示。

## 2026-11-28 22:25 —— 声卡 + 3.5mm 耳机打通

### 硬件层（本来就正常）

```
0 [Raphael]: sm8150_raphael - Raphael
WCD934x codec: probe 成功，mixer 控制齐全（CDC_IF TX0..TX13 等）
input: Raphael Headset Jack      ← 3.5mm 插孔检测（MBHC 阻抗检测 HPH_L/HPH_R）
```

### 缺的是 UCM 配置

```
MultiMedia1: ASoC: no backend DAIs enabled ... missing ALSA mixer-based routing or UCM profile
aplay -D plughw:0,0 → EINVAL
```

DPCM 的前台 PCM 必须靠 UCM 把 mixer 路由设好才能连到后台 DAI。

### 修法

1. 从 GengWei 的 `alsa-xiaomi-raphael` 包提取 UCM：
   ```
   /usr/share/alsa/ucm2/Raphael/{HiFi.conf,Raphael.conf}
   /usr/share/alsa/ucm2/conf.d/sm8150_raphael/{HiFi.conf,sm8150_raphael.conf,xiaomi-XiaomiRedmiK20Pro.conf}
   ```
2. 装 `alsa-ucm-utils`（**注意**：`alsaucm` 在这个包里，不是 `alsa-utils`）
3. 设置路由：
   ```
   alsaucm -c Raphael list _verbs                          → 0: HiFi
   alsaucm -c Raphael set _verb HiFi set _enadev Speaker   → 喇叭（TFA9874）
   alsaucm -c Raphael set _verb HiFi set _enadev Headphone → 3.5mm 耳机（WCD9340，单数 Headphone！）
   aplay -D plughw:0,0 /usr/share/sounds/alsa/Front_Center.wav   → 正常播放
   ```

### 备注

PipeWire 仍显示「虚拟输出」sink（它自己的 UCM 匹配还没成功），
但底层 ALSA 已完全可用；后续可调 PipeWire 的 UCM 匹配或直接用 ALSA。

## 2026-11-28 22:28 —— 隐藏蓝牙；麦克风待补 UCM

- 蓝牙在 GNOME 里隐藏（控制器本来就注册不上）：
  ```
  systemctl disable --now bluetooth && systemctl mask --now bluetooth
  → masked / inactive
  ```
- 麦克风：`arecord -D plughw:0,0` 仍是 EINVAL —— 与放音同一个原因：
  **UCM 里没有 Mic 设备**（`HiFi.conf` 只有 `Speaker`、`Headphone` 两节），
  所以采集 PCM 没有后端 DAI。
  已确认的采集控制齐全：`ADC MUX0..7`、`ADC1 Volume`、`CDC_IF TX0..TX13 MUX`；
  `arecord -l` 能看到 `MultiMedia1`/`MultiMedia2` 采集设备。
  下一步：给 UCM 加 `SectionDevice."Mic"`（WCD934x 路径：AMIC → ADC → DEC0 →
  CDC_IF TX0 → slimbus → MultiMedia capture），然后
  `alsaucm -c Raphael set _enadev Mic` + `arecord`。

## 2026-11-28 22:32 —— 蓝牙隐藏 + 麦克风 UCM 段（采集仍受限）

### 蓝牙隐藏

```
systemctl disable --now bluetooth && systemctl mask --now bluetooth
→ masked / inactive
```

### 麦克风

UCM 里原本只有 `Speaker` / `Headphone`，没有采集设备。已给**两个** UCM 文件都加上 `Mic` 段：

- `/usr/share/alsa/ucm2/Raphael/HiFi.conf`
- `/usr/share/alsa/ucm2/conf.d/sm8150_raphael/HiFi.conf` ← **卡实际用的是这个**

```ini
SectionDevice."Mic" {
	EnableSequence [
		cset "name='ADC MUX0' AMIC"
		cset "name='ADC1 Volume' 20"
		cset "name='DEC0 Volume' 84"
		cset "name='CDC_IF TX0 MUX'" DEC0"
	]
	DisableSequence [ cset "name='CDC_IF TX0 MUX' ZERO" ]
	Value { CapturePriority 100  CapturePCM "hw:0,0" }
}
```

`alsaucm -c sm8150_raphael set _verb HiFi set _enadev Mic` 现在**成功**，
mixer 也按预期设置（ADC MUX0=AMIC、CDC_IF TX0 MUX=DEC0）。

但 `arecord -D plughw:0,0` 仍然 `EINVAL`（三种格式都试过）。

### 结论：采集需要内核侧改动

采集的 DPCM 前端（MultiMedia1 capture）没有可用的后端 DAI —— 这是
**sm8150 machine 驱动的 DPCM 链路定义**问题（app 侧的 q6routing 在主线里没有对应），
单纯改 UCM 解决不了。要支持录音需要改内核的 `snd_soc_dai_link`/路由。
