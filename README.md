# GK6323V100C MediaBox Q7 — Linux 6.18.y

数码视讯 **MediaBox Q7**（Goke GK6323V100C，**1 GiB** DDR / 8 GiB eMMC）在官方
[HiSilicon-Development/linux-6.18.y](https://github.com/HiSilicon-Development/linux-6.18.y)
上的板级适配仓库。

本仓库**只保存板级覆盖文件**（内核配置 + 设备树 + 构建/打包脚本），不重复存放内核源码。
内核在构建时从官方仓库拉取，因此本仓库体积很小、内核升级只需改一个 ref。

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
| `CONFIG_LOCALVERSION` | `-cm311-5s` | `-mediabox-q7` |
| `CONFIG_CMA_SIZE_MBYTES` | 384 | 256 |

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
│   └── gk6323v100c-mediabox-q7.dts      板级设备树（1 GiB 适配）
├── drivers-external/
│   ├── README.uwe5621ds.md              UWE5621DS 树外无线驱动接入说明
│   └── uwe5621/                         驱动源码落地目录（用脚本拉取）
├── firmware-external/
│   └── uwe5621/                         固件落地目录（wcnmodem.bin + 校准 ini）
├── manifest/
│   └── default.xml                      可选的 repo 同步清单
├── scripts/
│   ├── build-kernel.sh                  本地构建脚本（补丁 + 打包全流程）
│   ├── fetch-uwe5622.sh                 拉取并打补丁 UWE5621DS 树外驱动
│   ├── mk-images.sh                     打 boot.img / dtbo.img（可对已有产物重打包）
│   └── patch-dtb-fallback.sh            给内核插 DTB 兜底启动代码
├── docs/
│   └── Q7-适配清单.md                    板级差异、待确认项与验证方法
└── README.md
```

---

## 3. 构建

### 方式一：GitHub Actions（推荐）

推送到 `main` / `master` 即自动构建，或在 Actions 页手动 `Run workflow`（可指定内核 ref）。
产物 `gk6323v100c-mediabox-q7-<版本>.tar.gz` 内含：

- `boot.img` — **legacy uImage，可直接刷** `/dev/mmcblk0p15`
- `dtbo.img` — 2 MiB，可直接刷 `/dev/mmcblk0p10`
- `Image` — 裸内核，仅供核对（**不能直接刷**，bootm 不认）
- `gk6323v100c-mediabox-q7.dtb` — 板级设备树（**内含内核命令行**，见下方提示）
- `modules/` — 内核模块，**含 `gk-vdec.ko` 无状态硬解驱动**

> 本机 U-Boot 的启动命令是 `bootm 0x04000000`，只认 legacy uImage 或 FIT。直接刷
> 裸 `Image` 会停在 `Wrong Image Format for bootm command`。用 `scripts/mk-images.sh`
> 可对已有的 `Image` + `.dtb` 重打包，**不需要重编内核**。
>
> 设备树的 `/chosen` 里**内置了内核命令行**（含 `blkdevparts` 与 `root=/dev/mmcblk0p18`）。
> 本机 `bootm 0x04000000` 不带 fdt 参数，U-Boot 的 `bootargs` 以 legacy ATAGS 传递，
> 而 arm64 内核不读 ATAGS，只认设备树里的 `bootargs`——不写在这里，内核就会因没有
> `root=` 与 `blkdevparts` 而 `VFS: Unable to mount root fs` panic。

### 方式二：本地

```bash
./scripts/build-kernel.sh /path/to/workdir
```

首次执行会在该目录 `git clone --depth=1` 官方内核，随后应用 DTB 兜底补丁、覆盖板级
文件、编译，并自动打成本仓库的两个可刷镜像。需要宿主机装有 `gcc-aarch64-linux-gnu`、
`bc bison flex`、`libssl-dev libelf-dev`、`device-tree-compiler`、`u-boot-tools`。

### 方式三：只改了设备树（快速重打包）

改的若是 `dts/` 下的设备树，Image 无需重编：

```bash
DTB_ONLY=1 ./scripts/build-kernel.sh /path/to/workdir
```

只重编一个 dtb（数十秒）并重新打包 `boot.img` / `dtbo.img`，内核 `Image` 沿用上次产物。
前置条件是该工作目录跑过一次完整构建（`out/Image` 已存在）。

> 若改用官方的 `repo` + `build/kernel.py` 体系，把 `configs/` 与 `dts/` 两个文件
> 拷进内核树的对应目录，并注意 `kernel.py` 内置的板级校验只认 `cm311-5s` /
> `cm311-3` 等机型，需自行扩一个 `mediabox-q7` 条目，或直接使用本仓库脚本绕开。
> 更要注意它的**分区落位假设与本机不同**（见第 5 节）。

---

## 4. 本仓库带来的能力

改用官方 6.18.y 后，相较自维护的 7.4-rc3 方案，可直接获得：

- **无状态硬件解码** `gk-vdec`（VDH V5R7B5 / VFMW v6.2）：4Kp60 H.265 / AVS2、
  4Kp30 H.264、VP9 等，走标准 V4L2 stateless 接口，可由 HiVXE 版 FFmpeg 调用。
- **完整 CRG 时钟 provider**：`goke_crg` 以时钟框架形式导出各路时钟，eMMC 可走
  `MMC_DW_HI3798MV200` 驱动（DDR 模式的前提），无需自写门控。
- **GPU `lima`**（Mali-450）、**`histb-vdp` + `histb-hdmi`** 显示、**`histb-aiao`** 音频。
- **`histb-venc` / `histb-vpss` / `histb-jpgd` / `histb-png`** 视频编码与图像硬解。

---

## 5. 刷机前必须核对的两件事（均已确认）

详见 [docs/Q7-适配清单.md](docs/Q7-适配清单.md)。

1. **本机用的是原厂 18 分区布局**：内核 p15、dtb p10、rootfs p18（`root=/dev/mmcblk0p18`），
   与官方的 5 分区（内核 p4、`root=/dev/mmcblk0p5`）完全不同。**不要套用官方
   `kernel.py` / `update.sh` 的落位**。
   分区表本身由设备树内置的 `blkdevparts` 声明（eMMC 上没有 MBR/GPT），所以
   `boot.img`（p15）与 `dtbo.img`（p10）**必须成对刷**；只刷内核不刷 dtb，
   内核会因拿不到 `blkdevparts` / `root=` 而停在 `VFS: Unable to mount root fs`。
2. **板载无线芯片已确认为 UNISOC UWE5621DS**（主板照片 + 规格书）。该芯片不在
   Linux 主线，走树外 ko + 外置固件，接入说明见 `drivers-external/README.uwe5621ds.md`。
3. **LED GPIO 待核对**：设备树沿用 CM311-5S 参考值（红灯 `GPIO5_0`、绿灯 `GPIO5_4`），
   Wi-Fi 复位 `GPIO4_3` 走同一 SoC 同一 SDIO 槽位、按可信值采用。

---

## 6. 免责声明

本仓库仅供个人技术研究与开源社区交流。刷机与底层存储调试存在变砖风险，
操作前请备份原厂 Fastboot、hwconfig 与 BL31 分区。使用即代表自行承担全部后果。
