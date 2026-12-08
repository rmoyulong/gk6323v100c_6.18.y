#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 把编好的裸 Image + 板级 dtb 打成本机 U-Boot 认得的可刷产物。
#
# 为什么必须打包：本机 bootcmd 是 `bootm 0x04000000`，U-Boot 的 bootm 只认
# legacy uImage（magic 0x27051956）或 FIT。直接刷裸 Image 会停在
#     Wrong Image Format for bootm command
#     ERROR: can't get kernel image!
#
# 产物：
#   boot.img   legacy uImage = (Image + dtb 拼接) + 64 字节头   刷 mmcblk0p15
#   dtbo.img   dtb 置于偏移 0、0x00 补齐到正好 2 MiB            刷 mmcblk0p10
#
# 用法：
#   ./scripts/mk-images.sh <含 Image 与 *.dtb 的目录> [输出目录]
#
# 可直接对 CI 产出的 tar.gz 解包目录运行，**不需要重新编译内核**。
set -Eeuo pipefail

SRC=${1:?用法: mk-images.sh <含 Image 与 *.dtb 的目录> [输出目录]}
OUT=${2:-$SRC}

# uImage 头内地址：与仓库既有 7.4 线一致（实机 boot.img 实测值，勿随意改）
UIMAGE_LOADADDR=${UIMAGE_LOADADDR:-0x02000000}
UIMAGE_ENTRYADDR=${UIMAGE_ENTRYADDR:-0x02000000}
# U-Boot bootcmd：mmc read 0 0x03FFC000 0x19000 0x20 → 32 块 = 16 KiB
DTB_WINDOW=${DTB_WINDOW:-16384}
# bootm 前检查 uImage 的 ih_size；原厂 14,028,744 字节可正常启动
BOOTM_LIMIT_MB=${BOOTM_LIMIT_MB:-14}
# boot 分区容量（mmcblk0p15 = 60 MiB）
BOOT_PART_MB=${BOOT_PART_MB:-60}
# dtbo 分区容量（mmcblk0p10 = 2 MiB，与产物同尺寸）
DTBO_SIZE=${DTBO_SIZE:-2097152}

die() { echo "::error::$*" >&2; exit 1; }

IMG="$SRC/Image"
[ -f "$IMG" ] || die "找不到 $IMG"

DTB=$(find "$SRC" -maxdepth 1 -name '*.dtb' -printf '%f\n' 2>/dev/null | head -1 || true)
[ -n "${DTB:-}" ] || die "$SRC 下找不到 .dtb"
DTB="$SRC/$DTB"

command -v mkimage >/dev/null 2>&1 || die "缺 mkimage（apt install u-boot-tools）"

mkdir -p "$OUT"

ISIZE=$(stat -c%s "$IMG")
DTBSIZE=$(stat -c%s "$DTB")
echo "Image=$ISIZE 字节, dtb=$DTBSIZE 字节 ($(basename "$DTB"))"

# --- boot.img -------------------------------------------------------------
cat "$IMG" "$DTB" > "$OUT/Image-dtb"
MAGIC=$(dd if="$OUT/Image-dtb" bs=1 skip="$ISIZE" count=4 2>/dev/null | od -A n -t x1 | tr -d ' \n\t')
echo "dtb 追加处魔数=$MAGIC（应为 d00dfeed）"
[ "$MAGIC" = "d00dfeed" ] || die "设备树追加位置错误，魔数不是 d00dfeed"

# dtb 体积硬校验：U-Boot 从 p10 只读 16 KiB 到 0x03FFC000（紧贴内核加载地址
# 0x04000000 之下）。dtb 一旦超窗口，尾部会被随后读入的内核覆盖 → 内核解析
# 设备树失败 → 开机红灯循环。
if [ "$DTBSIZE" -gt "$DTB_WINDOW" ]; then
    echo "::error::设备树 $DTBSIZE 字节 > ${DTB_WINDOW} 字节读取窗口（mmcblk0p10）"
    echo "::error::处理：① 精简 dts（先删无消费者的 gpio、未用的 uart/spi/i2c 节点）；"
    echo "::error::      ② 或改用 FIT 打包（dtb 随内核放 p15，不受 16 KiB 窗口限制）"
    exit 1
fi
echo "设备树窗口占用：$DTBSIZE / $DTB_WINDOW 字节（剩余 $((DTB_WINDOW - DTBSIZE))）"

mkimage -A arm64 -O linux -T kernel -C none \
    -a "$UIMAGE_LOADADDR" -e "$UIMAGE_ENTRYADDR" \
    -n "GK6323V100C MediaBox Q7 Linux" \
    -d "$OUT/Image-dtb" "$OUT/boot.img"
echo "=== uImage 头信息 ==="
mkimage -l "$OUT/boot.img"

FSIZE=$(stat -c%s "$OUT/boot.img")
DSIZE=$(( FSIZE - 64 ))          # 去掉 64 字节 legacy 头，这个才是 bootm 看的数
echo "boot.img=$FSIZE 字节，ih_size=$DSIZE 字节 = $(( DSIZE / 1024 / 1024 )) MiB"
echo "对照：原厂 boot.img 14,028,808 字节（ih_size 14,028,744）可正常启动"

[ "$FSIZE" -gt $(( BOOT_PART_MB * 1024 * 1024 )) ] \
    && die "boot.img 超过 boot 分区容量 ${BOOT_PART_MB} MiB"
[ "$DSIZE" -gt $(( BOOTM_LIMIT_MB * 1024 * 1024 )) ] \
    && die "ih_size 超过 ${BOOTM_LIMIT_MB} MiB 门限"
rm -f "$OUT/Image-dtb"

# --- dtbo.img -------------------------------------------------------------
cp "$DTB" "$OUT/dtbo.img"
truncate -s "$DTBO_SIZE" "$OUT/dtbo.img"
echo "dtbo.img 已生成（$(stat -c%s "$OUT/dtbo.img") 字节，dtb 在偏移 0，占用 $DTBSIZE 字节）"

echo
echo "== 产物"
echo "   $OUT/boot.img  → 写 /dev/mmcblk0p15（boot）"
echo "   $OUT/dtbo.img  → 写 /dev/mmcblk0p10（dtbo）"
