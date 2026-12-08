# flash/ — 分区表、kernel.img 布局与整机刷写

本机：数码视讯 MediaBox Q7（GK6323V100C），**1 GiB 内存**（单颗 CXMT CXDB3ABAM-MK）。

## 一、两套分区方案

| 文件 | 用途 |
| --- | --- |
| `分区表_6.18y.xml` | 现用：**大分区（作者/官方 5 分区）**，rootfs 占满余下 |
| `分区表_原厂18分区.xml` | 回退：原厂 18 分区，7.4 那套 Debian 在此 |

### 大分区（5 分区）布局

| 分区 | Start | Length | 镜像 |
| --- | --- | --- | --- |
| fastboot | 0 | 1M | fastboot.img（用 Q7 原厂那份） |
| bootargs | 1M | 1M | bootargs.img（作者原版，内含 U-Boot 环境与 bootcmd） |
| hwconfig | 2M | 1M | hwconfig.img（`cm311-5s-idgen.exe` 生成，写 MAC） |
| kernel | 3M | 16M | **kernel.img**（见第三节） |
| rootfs | 19M | `-`（占满余下 ≈ 7.26 GiB） | rootfs.img |

相对作者原始分区表，**唯一改动是 rootfs 的 Length 由 `1024M` 改为 `-`**。

作者整机包里自带两份 xml：`first-flash-with-hwconfig.xml` 里 `fastboot` 一项 `Sel="0"`
（不刷、保留原机 fastboot），其余四项全刷；`full.xml` 五项全刷。本目录的
`分区表_6.18y.xml` 与之等价。

## 二、rootfs 扩容（首次开机必做一次）

`Length="-"` 只把分区划大，`rootfs.img` 里的 ext4 仍是原尺寸。首次进系统后：

```bash
resize2fs /dev/mmcblk0p5          # 5 分区方案下 rootfs 是第 5 个
df -h /
```

## 三、p4 `kernel.img` 的真实内部布局（2026-12-08 实测）

p4 整分区（16 MiB）是一枚自解压 uImage：

```
偏移 0        一枚 legacy uImage
              -A arm -O u-boot -T standalone -C gzip
              name = Linux-6.18.y-mediabox-q7（自编版）
              load = entry = 0x12000000
  └ 解压后三段（逐字节实测，三份整机包完全一致）：
       偏移 0x00000   引导码（含字面量池）
       偏移 0x06380   真设备树 DTB（槽 12224 字节）
       偏移 0x09340   arm64 Linux Image
```

引导码把设备树搬到 `0x00020000`、Image 搬到 `0x02000000` 后热复位进 BL31。
**设备树的 `/chosen/bootargs` 已内置命令行，故 U-Boot 无需传第三个 fdt 参数，
也不需要 DTB 兜底补丁。**

引导码把 DTB / Image 的**文件内偏移**写死在字面量池里（这就是它们不能随便挪位的原因）：

| 偏移 | 含义 |
| --- | --- |
| `0x290` | DTB 地址 = 基址 + `0x6380` |
| `0x294` / `0x2b0` | DTB 长度（真 DTB totalsize） |
| `0x298` | Image 地址 = 基址 + 落点 |
| `0x29c` / `0x2a8` / `0x2b4` | Image 长度（内嵌字节数） |

`scripts/make-bundle-kernel.py` 用骨架 `scripts/bundle-skeleton.bin` +
自编 `Image` / `.dtb` 组装完整 16 MiB 镜像，替换 DTB/Image 后同步改写上述 5 个常量，
**无需重新编译引导码**。

## 四、1 GiB 适配（本机必做，作者原版按 2 GiB 配）

| 项目 | 作者原版（CM311-5S-ZG，2 GiB） | 本机（1 GiB） |
| --- | --- | --- |
| `/memory` 可见内存 | `0x70000000`（1792 MiB） | **`0x40000000`（1024 MiB）** |
| `media-smmu` CMA 区间 | `0x30000000..0x47ffffff`（384 MiB） | **`0x30000000..0x3fffffff`（256 MiB）** |
| `handoff@0` / `bl31@8020000` | 不变 | 不变（均在 1 GiB 内） |

原版 CMA 末址 `0x48000000` 已越过 1 GiB 物理上限 `0x40000000`；不改就会出现
「描述的内存比物理多」，访问不存在的物理地址即触发硬复位。

### 4.1 生成自编内核的 kernel.img

```bash
./scripts/build-kernel.sh /path/to/workdir        # 一步到位，产出 out/kernel.img
# 或只对已有 Image + dtb 重新组装（不重编内核）：
python3 scripts/make-bundle-kernel.py \
    --skeleton scripts/bundle-skeleton.bin \
    --image out/Image --dtb out/gk6323v100c-mediabox-q7.dtb \
    --out out/kernel.img --name "Linux-6.18.y-mediabox-q7"
```

自编的 `.dtb` 里 `/memory` 已是 1 GiB、CMA 已是 256 MiB（写死在
`dts/gk6323v100c-mediabox-q7.dts`）。

### 4.2 生成作者原版适配版（内核不动）

```bash
python3 scripts/make-kernel-img.py <作者原版 kernel.img> <输出 kernel.img> --mem 1G --cma 256M
```

脚本自动识别布局并**只改设备树，内核 Image 与引导码一字不动**。bundle 形态下实测
全镜像仅 **2 个字节**变化（`/memory` 的 `0x70→0x40`、CMA 的 `0x18→0x10`），
解压前后长度不变（11,807,560 字节），`ih_size` / `ih_dcrc` / `ih_hcrc` 均重算并自校验通过。

## 五、刷写顺序

1. 进 U-Boot，确认选了 **mv200（GK6323）** 芯片档；DDR 相关设置不要动。
2. `fastboot.img` 用 **Q7 原厂**那份；`hwconfig.img` 用 `cm311-5s-idgen.exe` 生成，MAC 填本机 `9C:62:AB:DD:7D:5C`。
3. 按 `分区表_6.18y.xml`（或 `first-flash-with-hwconfig.xml`）整机刷写。
4. 首次开机 `resize2fs /dev/mmcblk0p5`。

**只换内核**（分区表已是大分区、系统能启动）时，可只把新的 `kernel.img` 刷到 p4，
p1/p2/p3 保持原样；刷完 `uboot` 侧无需改动 bootcmd。

## 六、回退到 7.4（18 分区）

用 `分区表_原厂18分区.xml` 重刷分区表，再刷 7.4 的 `boot.img`（p15）与 `dtbo.img`（p10）。
旧 18 分区编译产物由 `scripts/mk-images.sh` + `scripts/patch-dtb-fallback.sh` 生成。
