# 板载无线：UNISOC UWE5621DS 外置驱动接入说明

本目录用于放置 **不在 Linux 主线** 的板载无线模组驱动与固件。内核树（官方
`linux-6.18.y`）只提供 SDIO 总线、上电时序与 `cfg80211`/`mac80211` 框架，
不包含也不会包含展锐 UWE5621DS 的驱动本体。

好消息是这套驱动与固件**已有可用的公开来源**（见 §3、§4），三个必踩的编译/运行
坑也已定位并给出修法（§5）。本目录因此只剩三步：**拉取 → 打补丁 → 放进构建**，
已提供脚本骨架 `scripts/fetch-uwe5622.sh`。

## 1. 硬件事实（已据主板照片与规格书确认）

| 项目 | 内容 |
| --- | --- |
| 模组 | 紫光展锐 UNISOC **UWE5621DS**（Wi-Fi + BT combo） |
| 芯片 ID | **0x56630001**（同款芯片在另一平台实测的 SDIO 设备 ID，用于核对芯片与 ini 文件名） |
| Wi-Fi | 802.11 a/b/g/n/ac，2.4G + 5G，2T2R，走 **SDIO**（mmc1） |
| 蓝牙 | 经典蓝牙 + BLE，走 **TTY over SDIO**（配合内核 `hci_uart`） |
| 参考晶振 | 模组旁 26 MHz |
| SDIO 控制器 | mmc1 `0xf9c40000`，中断 86，CRG ciu/biu 双时钟，复位 `0x28c/bit4` |
| 模组上电复位 | **GPIO4_3**，低→高，`post-power-on-delay-ms = 100` |
| SDIO 中断 | 默认 **in-band**（复用 DAT[1]，`cap-sdio-irq`）；除非量到独立 HOST_WAKE 走线，否则不改 OOB |
| 起机频率 | 25 MHz（枚举稳定后再评估 50 MHz） |

> 丝印被金属屏蔽罩纹理覆盖，型号由「UNISOC 大芯片 + 26 MHz 晶振 + SDIO 槽位 +
> 整机规格书双频 ac 2T2R」综合判定；芯片 ID `0x56630001` 与同款芯片另一平台的
> 实测一致，两条独立证据指向同一颗芯片。仍建议首板启动后核对一次实际 SDIO ID。

## 2. 为什么内核树里没有、也不能直接编

- 官方 `linux-6.18.y` 的 `drivers/net/wireless/` 下无展锐 SDIO Wi-Fi 目录；
  `cm311_5s_defconfig` 只开 `CONFIG_CFG80211=m`、`CONFIG_BT=m`。
- 官方 manifest 曾引用独立无线驱动仓库 `mt7668`（路径 `drivers-ext/mt7668`），
  该仓库现已不可公开访问（404）。它证明官方的做法就是 **树外 ko**，
  本目录沿用同一约定，路径取 `drivers-external/uwe5621/`。
- 展锐原厂驱动早期只在 4.19 / 5.10 内核验证；§3 给出的这版仓库**自带 6.18
  兼容声明**，但仍需按 §5 打上三个补丁才能正确构建与运行。

## 3. 驱动出处

| 项目 | 内容 |
| --- | --- |
| 主仓库 | `https://github.com/armbian/uwe5622`（分支 `master`） |
| 上游 | 由 `EvilOlaf/uwe5622` fork 而来，Armbian 长期维护，自带 DKMS |
| 内核内路径 | `drivers/net/wireless/uwe5622/`（若将来被吸收进主线时的位置） |
| 兼容内核 | 仓库自述支持 6.1 / 6.12 / **6.18** / 7.0 / 7.1 —— 与本仓库 6.18 线一致 |
| 源码分块 | `unisocwcn/`（WCN 核心：`boot/ sdio/ gnss/ usb/ pcie/`）、`unisocwifi/`（Wi-Fi，基于 cfg80211）、`tty-sdio/`（蓝牙 TTY over SDIO） |
| 移植补丁上游 | `ophub/linux-6.18.y`（提交 `9bcb8ea`，§5 三个补丁已并入） |
| 另一份板级移植参考 | `w2xg2022/armbian`（"关 TF 卡、mmc 全给 Wi-Fi"的写法） |

**本项目接入方式**：脚本 `scripts/fetch-uwe5622.sh` 会把该仓库拉到
`drivers-external/uwe5621/` 并自动打上 §5 的三处修改；也可自行 `git clone`
后手工放置，脚本对已存在的目录做增量处理。

> 许可与版本：驱动为第三方源码，仓库本体不内置副本；请自行确认其许可证与
> 所拉取 ref 的兼容内核列表。**驱动与固件必须同源**（见 §4）。

## 4. 固件路径与文件

固件进 **rootfs**，不进 `Image`：

| 项目 | 内容 |
| --- | --- |
| 目录（本板采用） | `/lib/firmware/uwe5621ds/` |
| 主固件 | `wcnmodem.bin`（WCN 一体固件，WiFi+蓝牙共用） |
| 射频校准 | `wifi_56630001_3ant.ini`（文件名中的 `56630001` 即芯片 ID，`3ant` 为三天线） |

**实际只需要上面两个文件**（依据 armbian/uwe5622 源码核实）：

- `wcnmodem.bin`：WCN 核主固件，WiFi 与蓝牙共用这一个，无需单独的蓝牙固件；本方案不启用 GNSS，也不需要 `gnssmodem.bin`。
- `wifi_56630001_3ant.ini`：驱动在运行时按芯片 ID 与天线数动态拼名 `wifi_<chipid>_<n>ant.ini` 加载，必须与本机天线匹配，故从原厂固件取。
- 原厂目录里的 **`wifi.cfg` 不需要**：它是展锐原厂安卓老驱动读的板级配置，这份社区驱动（`rf_marlin3.c`）只读 ini，全树不引用 `wifi.cfg`，可一并备份但不进 rootfs 也不影响。
- 同目录的 `rtl88xx_*`、`MT76xx` 等是**外接 USB 网卡**的固件，与板载 UWE5622 无关，不要拷。

**放置路径（两条取固件路径都已对齐，只此一处）**：社区驱动的 `request_firmware` 以
`/lib/firmware/` 为搜索根、配合补丁后的固件名 `uwe5621ds/wcnmodem.bin`；直读分支的搜索根
也由补丁改回 `/lib/firmware/`，因此两个文件放 `/lib/firmware/uwe5621ds/` 即可一次命中。
`UNISOC_FW_PATH_CONFIG` 决定直读分支搜索根，`WCN_FW_NAME` 决定带前缀的固件名，二者已配套
（见 §5 坑二、坑三），不要单独改其中一个。

**来源**：最稳是这台盒子**原厂固件**里的固件目录（安卓多在
`/vendor/firmware`、`/vendor/etc/firmware` 或 `/system/etc/firmware`；Linux rootfs 则直接在
其 `lib/firmware/` 下）——射频校准与本机天线一致。

> 备用位置：把两个固件放进 `firmware-external/uwe5621/`，构建后随 rootfs 分发到
> `/lib/firmware/uwe5621ds/`。

## 5. 三个必要补丁

三个坑会在**不同阶段**卡住，缺一个就起不来。三个修改均已并入 `ophub/linux-6.18.y`
提交 `9bcb8ea`，脚本按同样内容就地修改。

### 坑一 · 多平台宏污染 → probe 前 Oops

- **现象**：模块一加载就崩，`fail_count` 取址 `NULL+0x1d0`，`marlin_probe()` 从未执行。
- **根因**：通用内核同时开了多平台宏，`CONFIG_RK_WIFI_DEVICE_UWE5621=y` 穿透进构建，
  注入 `-DCONFIG_WCN_PARSE_DTS`，把本平台赖以注册的静态 `platform_device` 经 `#if`
  裁掉，于是全局指针为空。
- **修法**：`unisocwcn/Makefile` **顶部**加 platform 守卫，把 RK / AW 两个平台宏强制置 `n`。

### 坑二 · 固件名漏目录前缀

- **现象**：固件加载"成功"但 CP 起不来，握手寄存器读回固件自带机器码 `0x1001ea40`，
  随后 SDIO 报 `-19`。
- **根因**：`WCN_FW_NAME` 只写 `wcnmodem.bin`，漏了 `uwe5621ds/`，内核加载到的是
  947 KB 的**裸固件**（无 WCNE 头）。
- **修法**：改成 `"uwe5621ds/wcnmodem.bin"`（与 §4 目录名一致）。
- **配套（易漏）**：固件名带子目录后，直读分支 `wcn_fw_path[0] + WCN_FW_NAME` 的搜索根
  必须是 `/lib/firmware/`；上游默认的 `UNISOC_FW_PATH_CONFIG="/lib/firmware/uwe5622/"` 会拼出
  双前缀 `/lib/firmware/uwe5622/uwe5621ds/wcnmodem.bin` 而打不开。补丁已把它就地改回
  `/lib/firmware/`（改原定义那一行，文件头 `export` 同名变量会被后段 `:=` 覆盖，无效）。

### 坑三 · 校准 ini 找不到

- **现象**：Wi-Fi 能起但射频参数缺失，关联后不稳或速率异常。
- **根因**：`rf_marlin3.c` 把 `CUSTOMIZE_WIFI_CFG_PATH` 当作**目录**，在其后
  `strcat` 动态文件名 `wifi_%8x_%dant.ini`（实测 chipid `0x56630001`、3 天线
  拼成 `wifi_56630001_3ant.ini`）；未定义该宏时默认目录是 `/lib/firmware`，
  而本平台文件在 `uwe5621ds/` 子目录。
- **修法**：顶层 `Makefile` 导出 `UNISOC_WIFI_CUS_CONFIG := /lib/firmware/uwe5621ds`
  （**只给目录**）。切勿写成 `$(src)/xxx.ini`——那是编译期源码树路径，运行时
  不存在，且文件名会被驱动再拼一次。
- **生效条件**：该变量由 `unisocwifi/Makefile` 消费（转成 `-DCUSTOMIZE_WIFI_CFG_PATH=...`），
  必须在顶层 `export`，子目录递归构建时才看得到。

> 三个补丁打全后，同款芯片在另一平台实测 5 GHz 可跑到 **332 Mbps**。

## 6. 模块加载时序

顺序不能颠倒，且**中间要等 2~3 秒**：

```sh
# 1) SDIO 桥（必须先）
insmod /lib/modules/$(uname -r)/extra/uwe5622_bsp_sdio.ko
sleep 3

# 2) Wi-Fi（依赖桥就绪 + mac80211/cfg80211 已载）
modprobe mac80211 cfg80211
insmod /lib/modules/$(uname -r)/extra/sprdwl_ng.ko

# 3) 蓝牙（配合内核 hci_uart）
insmod /lib/modules/$(uname -r)/extra/sprdbt_tty.ko
modprobe hci_uart
```

- `uwe5622_bsp_sdio.ko` 必须先行且**等够 2~3 秒**再装 Wi-Fi，否则拿不到芯片 ID、
  停在握手阶段。
- 稳定后写 `/etc/modules-load.d/uwe5621.conf` 时，`sleep` 段要用 systemd 的
  `ExecStartPre=/bin/sleep 3` 之类表达，不要只写模块名。

## 7. 目录约定

```
drivers-external/
├── README.uwe5621ds.md        本文件
└── uwe5621/                   树外驱动源码（fetch 脚本拉到此处；存在 Makefile 才编译）
    ├── unisocwcn/             WCN 核心
    ├── unisocwifi/            Wi-Fi（cfg80211）
    ├── tty-sdio/              蓝牙 TTY over SDIO
    └── Makefile               kbuild 外部模块入口（make -C 内核树 M=此目录）
firmware-external/
└── uwe5621/                   固件（随 rootfs 分发到 /lib/firmware/uwe5621ds/）
```

> ko 与固件都不进 `Image`，不占用 boot 分区 14 MiB 上限；它们随 rootfs 分发。

## 8. 内核配置（已在 mediabox_q7_defconfig 打开）

```
CONFIG_WIRELESS=y（由 CFG80211 选中）
CONFIG_CFG80211=m
CONFIG_MAC80211=m
CONFIG_FW_LOADER=y
CONFIG_MMC=y / CONFIG_MMC_DW=y / CONFIG_MMC_DW_HI3798MV200=y
CONFIG_BT=m / CONFIG_BT_HCIUART=m
CONFIG_RFKILL=y
CONFIG_RTC_CLASS=y（树外 sprdbt_tty.ko 引用 rtc_time64_to_tm，见 §9）
```

## 9. 编译与产物

1. 先拉取并打补丁：

   ```sh
   ./scripts/fetch-uwe5622.sh --check    # 只报告会改什么，不动文件
   ./scripts/fetch-uwe5622.sh            # 真拉取 + 真打补丁
   ```

2. 构建脚本与 CI 检测到 `drivers-external/uwe5621/Makefile` 存在时，按标准 kbuild
   外部模块方式编译（入口方向不可写反）：

   ```sh
   make -C <内核树> M=<本目录> ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
     KERNELRELEASE=<版本串> \
     CONFIG_AW_WIFI_DEVICE_UWE5622=y \
     CONFIG_WLAN_UWE5622=m \
     CONFIG_TTY_OVERY_SDIO=m modules
   ```

   三个 CONFIG 与上游 `dkms.conf` 的 `MAKE[0]` 逐字一致：`CONFIG_AW_WIFI_DEVICE_UWE5622=y`
   选中 unisocwcn WCN 核心、`CONFIG_WLAN_UWE5622=m` 出 Wi-Fi、`CONFIG_TTY_OVERY_SDIO=m`
   出蓝牙。基础模块名由 `unisocwcn/Makefile` 的
   `MODULE_NAME := $(BSP_CHIP_ID)_bsp_$(WCN_HW_TYPE)` 决定：AW + UWE5622 分支
   `BSP_CHIP_ID := uwe5622`，故是 **`uwe5622_bsp_sdio.ko`**（同 dkms.conf 的
   `BUILT_MODULE_NAME[0]="uwe5622_bsp_sdio"`），**不是** `uwe5621_*`。三个 ko 装进
   模块树 `lib/modules/<版本串>/extra/uwe5621/` 并重建 depmod，随 `modules.tar.gz`
   分发；源码目录不存在则跳过，不影响内核本体构建。

   > 换平台宏会连带换掉基础模块名（`CFG_HI_*` / `CFG_AML_*` 分支为 `uwe5621_*`，
   > `CONFIG_RK/AW_WIFI_DEVICE_UWE5622` 分支为 `uwe5622_*`），构建脚本已同时兼容两个名字。
   >
   > **另一处构建前置**：蓝牙模块 `sprdbt_tty.ko` 引用内核导出符号 `rtc_time64_to_tm`
   > （定义在 `drivers/rtc/lib.c`，只在 `CONFIG_RTC_LIB` 下编译，而 `RTC_CLASS` 内含
   > `select RTC_LIB`）。defconfig 未开 `CONFIG_RTC_CLASS=y` 时，modpost 会报
   > `"rtc_time64_to_tm" [tty-sdio/sprdbt_tty.ko] undefined!` 并中止整个树外编译。
   > 本仓 `mediabox_q7_defconfig` 已包含该项（见 §8）。

   > 旧写法 `make -C drivers-external/uwe5621 KERNELDIR=... modules` 方向反了：
   > kbuild 不介入，顶层 Makefile 里 `$(src)` 为空，报
   > `cd: can't cd to /unisocwcn/` 与 `No rule to make target 'modules'`。

3. 若 6.18 编译仍报错，常见适配点：`ieee80211_*` 注册签名、`cfg80211_scan_info`、
   `mmc_send_*` 返回值、`request_firmware` 流程、时间函数 `jiffies/ktime`。

## 10. 板端加载与验证

```sh
# 1) 总线应能枚举到 SDIO func（芯片 ID 期望 0x56630001）
ls /sys/bus/sdio/devices
dmesg | grep -i mmc1

# 2) 按 §6 的时序装载三个 ko，再看固件与 wlan0
dmesg | grep -iE "uwe|sprd|wcn|firmware"   # 期望固件下载成功、注册 wlan0

# 3) 蓝牙
hciconfig

# 4) 联网
ip link set wlan0 up
wpa_supplicant -i wlan0 -c /etc/wpa_supplicant.conf
```

成功判据：出现 `wlan0`、`dmesg` 无 `firmware load failed` / SDIO `-110` 超时、
能同时扫到 2.4G 与 5G 热点并关联。

## 11. 已知坑位

- **枚举不到卡（无 new SDIO card）**：查 GPIO4_3 复位时序、SDIO 上拉与电源；
  先维持 25 MHz。
- **卡枚举 OK 但无中断 / wlan0 不出现**：in-band 与 OOB 选错。本板默认 in-band
  （`cap-sdio-irq`），不要在 dts 里凭空加 OOB `interrupts`。
- **加载即崩 / probe 前 Oops**：§5 坑一未打（平台宏污染）。
- **固件报错 `-19`、握手码 `0x1001ea40`**：§5 坑二未打（固件名缺前缀）。
- **firmware load failed**：固件路径/文件名与驱动期望不符，或没进 rootfs；
  `dmesg` 会打印它实际 `request_firmware` 的名字，按那个名字放。
- **一连 AP 就崩**：驱动与固件不同源，或 ini 校准不匹配本板天线（§5 坑三）。
- **蓝牙不通**：`hci_uart` 与 tty 设备要和实际走线一致，先确认蓝牙挂在哪个 tty。

## 12. 能抄与不能抄

- **能抄**：驱动本体、§5 三个补丁、§4 固件布局与命名、§6 加载时序——都与 SoC 无关。
- **不能抄**：另一平台 `meson-gx` 的"多 slot / 时分复用 / fastpath"与 e900 的引脚、
  overlay 写法。那是为"Wi-Fi 与 SD 卡共用同一条总线"造的；**本板 SDIO 是独立控制器
  （mmc1 `0xf9c40000`），不共用，也就不需要这套时分折腾**。
- **只有本板要做**：在设备树里描述这条 SDIO 总线、接上 GPIO4_3 复位，并把驱动的
  控制器选择（`sdio_host=` 一类参数，以驱动文档为准）指向 mmc1。
