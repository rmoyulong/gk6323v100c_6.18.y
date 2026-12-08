# 板载无线：UNISOC UWE5621DS 外置驱动接入说明

本目录用于放置 **不在 Linux 主线** 的板载无线模组驱动与固件。内核树（官方
`linux-6.18.y`）只提供 SDIO 总线、上电时序与 `cfg80211`/`mac80211` 框架，
不包含也不会包含展锐 UWE5621DS 的驱动本体。

## 1. 硬件事实（已据主板照片与规格书确认）

| 项目 | 内容 |
| --- | --- |
| 模组 | 紫光展锐 UNISOC **UWE5621DS**（Wi-Fi + BT combo） |
| Wi-Fi | 802.11 a/b/g/n/ac，2.4G + 5G，2T2R，走 **SDIO**（mmc1） |
| 蓝牙 | 经典蓝牙 + BLE，走 **UART**（hci_uart） |
| 参考晶振 | 模组旁 26 MHz |
| SDIO 控制器 | mmc1 `0xf9c40000`，中断 86，CRG ciu/biu 双时钟，复位 `0x28c/bit4` |
| 模组上电复位 | **GPIO4_3**，低→高，`post-power-on-delay-ms = 100` |
| SDIO 中断 | 默认 **in-band**（复用 DAT[1]，`cap-sdio-irq`）；除非量到独立 HOST_WAKE 走线，否则不改 OOB |
| 起机频率 | 25 MHz（枚举稳定后再评估 50 MHz） |

> 丝印被金属屏蔽罩纹理覆盖，型号由「UNISOC 大芯片 + 26 MHz 晶振 + SDIO 槽位 +
> 整机规格书的双频 ac 2T2R」综合判定，置信度高但非逐字读取。建议首板启动后用
> 原安卓系统的 Wi-Fi 芯片信息（或模组厂规格书）做最终复核；若实为同系列
> UWE5622 / 其它尾缀，固件文件名与驱动版本要随之更换，设备树基本不变。

## 2. 为什么内核树里没有、也不能直接编

- 官方 `linux-6.18.y` 的 `drivers/net/wireless/` 下无展锐 SDIO Wi-Fi 目录；
  `cm311_5s_defconfig` 只开 `CONFIG_CFG80211=m`、`CONFIG_BT=m`。
- 官方 manifest 曾引用一个独立无线驱动仓库 `mt7668`（路径 `drivers-ext/mt7668`），
  但该仓库现已不可公开访问（404）。它证明官方的做法就是 **树外 ko**，
  本目录沿用同一约定，路径取 `drivers-external/uwe5621/`。
- 展锐原厂驱动多只在 4.19 / 5.10 内核验证，直接拿到 6.18 编会有一批
  API 报错（`cfg80211`、`mmc`、`firmware loader` 接口变更），需要适配，
  不能拿到一个 ko 就 `insmod`。

## 3. 需要自备的三件套（必须同源、版本配套）

驱动、设备树、固件三者缺一会卡在不同阶段，且驱动与固件**必须来自同一套发布**，
混版本典型现象是「固件下载成功、wlan0 也在、一连 AP 就死机」。

1. **驱动源码**（树外），典型产物：
   - Wi-Fi：`uwe5621_sdio.ko`（部分版本叫 `sprd_wlan.ko` / `unisocwifi.ko`）
   - 蓝牙：`sprdbt_tty.ko`（配合内核 `hci_uart`）
2. **固件文件**，放入 rootfs 的 `/lib/firmware/`，常见两类命名（随驱动版本，二选一，不可混用）：
   - `…/uwe5621/`：`wrtc.bin`、`wddr.bin`、`wbsp.bin`
   - `…/unisoc/`：`wcnmodem.bin`、`wcn.bin`、`boot32.bin`、`nvram`（射频校准）
3. **设备树**：已在 `dts/gk6323v100c-mediabox-q7.dts` 配好（sdio + pwrseq + GPIO4_3）。

可获取方向（需自行核对许可与版本，仓库不内置来源 URL）：
- 展锐 / 模组厂提供的 SDK（首选，固件与校准最匹配本模组）；
- 同平台（RK / Allwinner / Amlogic，含 S905L3 魔百盒）BSP 中
  `kernel/drivers/net/wireless/uwe5621/` 目录，选标注支持 5.x/6.x 的较新分支；
- 固件从该盒子**原厂安卓固件**中提取最稳妥（`/vendor/etc/firmware` 或
  `/system/etc/firmware`），射频校准与本机天线一致。

## 4. 目录约定

```
drivers-external/
├── README.uwe5621ds.md        本文件
└── uwe5621/                   自备的树外驱动源码（构建时若存在才编译）
    ├── Makefile               支持 KERNELDIR= 指向本机构建树
    └── ...（core/ if/sdio/ bt/ 等，原样放入，勿改目录层级）
firmware-external/             自备固件（不进 Image，打进 rootfs）
└── uwe5621/ 或 unisoc/        wrtc.bin / wddr.bin / wbsp.bin 等
```

> ko 与固件都不进 `Image`，不占用 boot 分区 14 MiB 上限；它们随 rootfs 分发。

## 5. 内核配置（已在 mediabox_q7_defconfig 打开）

```
CONFIG_WIRELESS=y（由 CFG80211 选中）
CONFIG_CFG80211=m
CONFIG_MAC80211=m
CONFIG_FW_LOADER=y
CONFIG_MMC=y / CONFIG_MMC_DW=y / CONFIG_MMC_DW_HI3798MV200=y
CONFIG_BT=m / CONFIG_BT_HCIUART=m
CONFIG_RFKILL=y
```

## 6. 编译与产物

- 构建脚本检测到 `drivers-external/uwe5621/` 下存在 `Makefile` 时，
  会用本机构建树作为 `KERNELDIR` 额外编译，并把产物 ko 收进发布包的
  `modules-external/`；目录不存在则跳过，不影响内核本体构建。
- 树外驱动首次在 6.18 编译若报错，按报错逐个适配内核 API，常见改动点：
  `ieee80211_*` 注册签名、`cfg80211_scan_info`、`mmc_send_*` 返回值、
  `request_firmware` 流程、时间函数 `jiffies/ktime`。

## 7. 板端加载与验证

按顺序（建议先手动，稳定后再写 modules-load / systemd）：

```sh
# 1) 总线应能枚举到 SDIO func（厂商/设备 ID 因版本而异）
ls /sys/bus/sdio/devices
dmesg | grep -i mmc1

# 2) 装载 Wi-Fi（依赖 mac80211/cfg80211 先到位）
modprobe mac80211 cfg80211
insmod /lib/modules/$(uname -r)/extra/uwe5621_sdio.ko
dmesg | grep -iE "uwe|sprd|wcn|firmware"   # 期望固件下载成功、注册 wlan0

# 3) 蓝牙
insmod .../sprdbt_tty.ko
modprobe hci_uart
hciattach /dev/ttySx sprd 921600   # ttySx 以蓝牙实际 UART 为准
hciconfig

# 4) 联网
ip link set wlan0 up
wpa_supplicant -i wlan0 -c /etc/wpa_supplicant.conf
```

成功判据：出现 `wlan0`、`dmesg` 无 `firmware load failed` / SDIO `-110` 超时、
能扫到 2.4G 与 5G 热点并关联。

## 8. 已知坑位

- **枚举不到卡（无 new SDIO card）**：查 GPIO4_3 复位时序、SDIO 上拉与电源；
  先维持 25 MHz。
- **卡枚举 OK 但无中断 / wlan0 不出现**：in-band 与 OOB 选错。本板默认 in-band
  （`cap-sdio-irq`），不要在 dts 里再凭空加 OOB `interrupts`。
- **firmware load failed**：固件路径/文件名与驱动期望不符，或没进 rootfs；
  `dmesg` 会打印它实际 `request_firmware` 的名字，按那个名字放。
- **一连 AP 就崩**：驱动与固件不同源，或 nvram 校准不匹配本板天线。
- **蓝牙不通**：UART 串口号与流控要和板级走线一致，先确认蓝牙接到哪个 uart。
