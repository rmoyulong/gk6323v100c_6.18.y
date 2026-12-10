# GK6323V100C MediaBox Q7 — Linux 6.18.y

数码视讯 **MediaBox Q7**（Goke GK6323V100C，**1 GiB** DDR / 8 GiB eMMC）在官方
[HiSilicon-Development/linux-6.18.y](https://github.com/HiSilicon-Development/linux-6.18.y)
上的板级适配仓库。

本仓库**只保存板级覆盖文件**（内核配置 + 设备树 + 构建/打包脚本 + bundle 骨架），
不重复存放内核源码。内核在构建时从官方仓库拉取，因此本仓库体积很小、内核升级只需改一个 ref。

**产出形态：大分区（作者/官方 5 分区）布局的 p4 `kernel.img`**，与作者 `ttl_2G.zip`
整机包同构，整刷 `mmcblk0p4` 即可换内核，无需重刷分区表。

---

## 1. 与官方 CM311-5S-ZG 基线的关系

官方那棵树面向 **中国移动 CM311-5S-ZG（2 GiB）**，其板级文件是本仓库的直接来源：

| 项目 | 官方 CM311-5S-ZG | 本仓库 MediaBox Q7 |
| --- | --- | --- |
| 内核配置 | `arch/arm64/configs/cm311_5s_defconfig` | `configs/mediabox_q7_defconfig` |
| 设备树 | `arch/arm64/boot/dts/goke/gk6323v100c-cm311-5s.dts` | `dts/gk6323v100c-mediabox-q7.dts` |
| `model` | `China Mobile CM311-5S-ZG` | `Sumavision MediaBox Q7 (GK6323V100C, 1 GiB)` |
| 可见内存 | 1792 MiB（`0x70000000`） | **1 GiB（`0x40000000`）** |
| 媒体 CMA | 384 MiB（`0x30000000..0x47ffffff`） | **256 MiB（`0x30000000..0x3fffffff`）** |
| 内核/模块版本串 | `6.18.67-cm311-5s` | **`6.18.67-mediabox_q7`**（板名作后缀：depmod 只认以 `数字.数字` 开头的版本串；命令行注入 `KERNELRELEASE`，`CONFIG_LOCALVERSION` 置空） |
| `CONFIG_CMA_SIZE_MBYTES` | 384 | 256 |
| 内核命令行 | 官方 5 分区 | **作者 5 分区**（`root=/dev/mmcblk0p5`） |

其余（SoC 公共设备树 `gk6323v100c.dtsi`、eMMC/USB/GPU/HDMI/VDP/VDEC 驱动、
`ARCH_GOKE` 平台代码）两份完全共用，无需改动。

**CMA 为什么必须改**：官方 384 MiB 池的末址是 `0x48000000`，已越过本机 1 GiB 物理
上限 `0x40000000`。若照抄，CMA 会落在不存在的物理地址上。本仓库压缩为 256 MiB，
区间 `0x30000000..0x3fffffff` 恰好收在 1 GiB 边界内。

---

## 2. 目录结构

```text
.
├── .github/workflows/build-kernel.yml   内核构建工作流（CI）
├── configs/
│   └── mediabox_q7_defconfig            内核配置（基于官方 cm311_5s_defconfig）
├── dts/
│   └── gk6323v100c-mediabox-q7.dts      板级设备树（1 GiB 适配 + 大分区命令行）
├── drivers-external/
│   ├── README.uwe5621ds.md              UWE5621DS 树外无线驱动接入说明
│   └── uwe5621/                         驱动源码落地目录（用脚本拉取）
├── firmware-external/
│   └── uwe5621/                         固件落地目录（wcnmodem.bin + 校准 ini）
├── flash/
│   ├── 分区表_6.18y.xml                 现用：大分区（作者 5 分区），rootfs 占满余下
│   ├── 分区表_原厂18分区.xml             回退：原厂 18 分区
│   └── README.md                        分区表 / kernel.img 内部布局 / 刷写顺序
├── manifest/
│   └── default.xml                      可选的 repo 同步清单
├── scripts/
│   ├── build-kernel.sh                  本地构建脚本（覆盖 → 编译 → 打包全流程）
│   ├── make-bundle-kernel.py            **组装 p4 kernel.img（大分区 bundle）**
│   ├── bundle-skeleton.bin              p4 引导码骨架（25,472 字节，三份整机包一致）
│   ├── make-modules-tar.sh              把 lib/modules/<release>/ 打成 modules.tar.gz
│   ├── make-kernel-img.py               就地改「作者原版」kernel.img 的内存/CMA（1 GiB）
│   ├── fetch-uwe5622.sh                 拉取 UWE5621DS 树外驱动（CoreELEC 源）
│   ├── patch-uwe5621-mainline.py        UWE5621DS 的 mainline 6.18 适配补丁（幂等）
│   ├── patch-dtb-fallback.sh            （旧 18 分区路线）DTB 兜底启动补丁
│   └── mk-images.sh                     （旧 18 分区路线）打包 boot.img / dtbo.img
├── docs/
│   └── Q7-适配清单.md                    板级差异、待确认项、验证方法
└── README.md
```

---

## 3. 构建

### 方式一：GitHub Actions（推荐）

推送到 `main` / `master` 即自动构建，或在 Actions 页手动 `Run workflow`（可指定内核 ref）。
产物 `gk6323v100c-mediabox-q7-<版本>.tar.gz` 内含：

- `kernel.img` — **16 MiB，整刷 `/dev/mmcblk0p4`**（大分区 bundle，可直接刷）
- `modules.tar.gz` — 解进 rootfs 的 `/lib/modules/<release>/`，**含 `snd-usb-audio.ko`**
- `Image` — 裸内核，仅供核对
- `gk6323v100c-mediabox-q7.dtb` — 板级设备树（**内含内核命令行**）
- `BUILD-INFO.txt` — 版本、内核 HEAD、产物落位说明

### 方式二：本地

```bash
./scripts/build-kernel.sh /path/to/workdir
```

首次执行会在该目录 `git clone --depth=1` 官方内核，随后覆盖板级文件、编译，
并自动产出 `out/kernel.img` 与 `out/modules.tar.gz`。需要宿主机装有
`gcc-aarch64-linux-gnu`、`bc bison flex`、`libssl-dev libelf-dev`、
`device-tree-compiler`、`python3`。

### 方式三：只改了设备树（快速重打包）

改的若是 `dts/` 下的设备树，Image 无需重编：

```bash
DTB_ONLY=1 ./scripts/build-kernel.sh /path/to/workdir
```

只重编一个 dtb（数十秒）并重新组装 `kernel.img`，内核 `Image` 沿用上次产物。
前置条件是该工作目录跑过一次完整构建（`out/Image` 已存在）。

---

## 4. 本仓库带来的能力

改用官方 6.18.y 后，可直接获得：

- **无状态硬件解码** `gk-vdec`（VDH V5R7B5 / VFMW v6.2）：4Kp60 H.265 / AVS2、
  4Kp30 H.264、VP9 等，走标准 V4L2 stateless 接口，可由 HiVXE 版 FFmpeg 调用。
- **完整 CRG 时钟 provider**：`goke_crg` 以时钟框架形式导出各路时钟，eMMC 可走
  `MMC_DW_HI3798MV200` 驱动（DDR 模式的前提），无需自写门控。
- **GPU `lima`**（Mali-450）、**`histb-vdp` + `histb-hdmi`** 显示、**`histb-aiao`** 音频。
- **`histb-venc` / `histb-vpss` / `histb-jpgd` / `histb-png`** 视频编码与图像硬解。
- **USB 音频**（`snd-usb-audio`）：官方 `cm311_5s_defconfig` 未开此项，本仓 defconfig
  已补 `CONFIG_SND_USB=y` + `CONFIG_SND_USB_AUDIO=m`，外接 USB 声卡可识别。
- **RTC 子系统**（`CONFIG_RTC_CLASS=y`）：树外 `sprdbt_tty.ko`（蓝牙）引用内核导出符号
  `rtc_time64_to_tm`，它定义在 `drivers/rtc/lib.c`、只在该 `CONFIG_RTC_LIB` 下编译，
  而 `menuconfig RTC_CLASS` 内含 `select RTC_LIB`。未开此项时树外编译会在 modpost
  报 `"rtc_time64_to_tm" [tty-sdio/sprdbt_tty.ko] undefined!` 而整体失败。
- **NFS 客户端 v3**（`CONFIG_NFS_FS=y` + `CONFIG_NFS_V3=y`）：`/etc/fstab` 用
  `nfsvers=3,proto=tcp` 挂载 NAS 共享。官方与作者 defconfig 均未开此项，缺了它
  `mount.nfs` 直接报 `failed to prepare mount: No such device`（内核无 nfs 文件系统）。
- **板载网口 MAC 固化**：`dts/` 的 `&ethernet` 节点写死
  `mac-address = [9c 62 ab dd 7d 5c]`，`hisi-femac` 驱动 probe 时经
  `of_get_mac_address()` 读取。作者原版靠 rootfs 服务从 p3(hwconfig) 读 MAC，
  换 rootfs 即失效、网卡退回 `eth_hw_addr_random()` 的随机地址；写进设备树后随内核生效。
- **板载无线启用套件**（`board/uwe5621/`）：Wi-Fi 加载顺序、蓝牙「wlan0 关联后才上电」、
  保守自愈、体检/验收脚本与 systemd 单元一整套；蓝牙那两条 Marlin3E 不支持的
  init 命令（`0x0C45` / `0x080F`）由 `scripts/patch-kernel-bt-marlin3e.py`
  在内核里**编译期跳过**（本内核树已裁掉 kprobes，故不用 kretprobe）。
  **蓝牙要出 `hci0` 还须 `CONFIG_BT_HCIUART_H4=y`**：6.18 里它是个 bool 且无
  `default y`，漏了它 `hci_uart.ko` 里就没有 H4，`btattach -P h4` 必失败。
  细节见 [board/uwe5621/README.md](board/uwe5621/README.md)。

---

## 5. 大分区刷写与 kernel.img

### 5.1 分区布局（作者/官方 5 分区）

| 分区 | Start | Length | 镜像 |
| --- | --- | --- | --- |
| fastboot | 0 | 1M | fastboot.img（**用 Q7 原厂那份**） |
| bootargs | 1M | 1M | bootargs.img（作者原版，含 U-Boot 环境与 bootcmd） |
| hwconfig | 2M | 1M | hwconfig.img（`cm311-5s-idgen.exe` 生成；**MAC 已内建在设备树，本项不再是 MAC 生效来源**） |
| kernel | 3M | 16M | **kernel.img**（本仓产出，见 5.2） |
| rootfs | 19M | `-`（占满余下 ≈ 7.26 GiB） | rootfs.img |

相对作者原始分区表，**唯一改动是 rootfs 的 Length 由 `1024M` 改为 `-`**。
本机 `blkdevparts` 与 `root=` 内建在设备树 `/chosen/bootargs`，即
`blkdevparts=mmcblk0:1M(fastboot),1M(bootargs),1M(hwconfig),16M(kernel),-(rootfs)`、
`root=/dev/mmcblk0p5`。

### 5.2 p4 `kernel.img` 内部布局（大分区 bundle，2026-12-08 实测）

p4 整分区（16 MiB）是一枚自解压 uImage（`-A arm -O u-boot -T standalone -C gzip`，
`load = entry = 0x12000000`）。解压后固定三段：

```text
偏移 0x00000   引导码（含字面量池；DTB/Image 的文件内偏移写死在这里）
偏移 0x06380   设备树 DTB（槽 12224 字节）
偏移 0x09340   arm64 Linux Image
```

引导码把设备树搬到 `0x00020000`、Image 搬到 `0x02000000` 后热复位进 BL31；
命令行内建在 DTB 的 `/chosen/bootargs`，**因此不需要 DTB 兜底补丁，也不经过 U-Boot 的 fdt 参数**。
`scripts/make-bundle-kernel.py` 用 `scripts/bundle-skeleton.bin` 骨架 + 自编 `Image`/`.dtb`
组装成完整 16 MiB 镜像，并同步改写骨架里的 5 个长度/地址常量。

### 5.3 模块

`modules.tar.gz` 解包即落在 `lib/modules/<release>/`（release 为 `6.18.67-mediabox_q7`）：

```bash
tar -xzf modules.tar.gz -C /            # 板端
tar -xzf modules.tar.gz -C <rootfs 根>  # 在别处做 rootfs 时
depmod -a <release>                     # 如需重建依赖
```

### 5.4 刷写顺序

1. 进 U-Boot，确认选了 **mv200（GK6323）** 芯片档；DDR 相关设置不要动。
2. `fastboot.img` 用 **Q7 原厂**那份；`hwconfig.img` 用 `cm311-5s-idgen.exe` 生成。
   MAC 已在设备树内建（`9C:62:AB:DD:7D:5C`），hwconfig 里的 MAC 不再是生效来源，留原值即可。
3. 按 `分区表_6.18y.xml`（或作者 `first-flash-with-hwconfig.xml`）整机刷写；
   **只换内核时**，可只重刷 `kernel.img` 到 p4（p1/p2/p3 保持原样）。
4. 首次开机 `resize2fs /dev/mmcblk0p5`。

---

## 6. 与作者预编译整机包 / 7.4 路线

- 作者 `ttl_2G.zip` 整机包与本仓产物**同构**（同为大分区 bundle）。要用作者内核时，
  用 `scripts/make-kernel-img.py` 只改设备树的内存/CMA 到 1 GiB，内核与引导码一字不动。
- 回退到 18 分区（7.4 那套 Debian）：用 `分区表_原厂18分区.xml` 重刷分区表，
  再刷 7.4 的 `boot.img`(p15) 与 `dtbo.img`(p10)。旧 18 分区编译产物由
  `scripts/mk-images.sh` + `scripts/patch-dtb-fallback.sh` 生成，本仓仍保留以备回退。

详见 [docs/Q7-适配清单.md](docs/Q7-适配清单.md) 与 [flash/README.md](flash/README.md)。

---

## 7. 免责声明

本仓库仅供个人技术研究与开源社区交流。刷机与底层存储调试存在变砖风险，
操作前请备份原厂 Fastboot、hwconfig 与 BL31 分区。使用即代表自行承担全部后果。
