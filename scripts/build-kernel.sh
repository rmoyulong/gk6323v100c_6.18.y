#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 本地构建 GK6323V100C MediaBox Q7（1 GiB）的 Linux 6.18.y 内核。
# 与 .github/workflows/build-kernel.yml 等价，供没有 CI 的环境使用。
#
# 用法：
#   ./scripts/build-kernel.sh /path/to/工作目录
#
# 首次执行会在工作目录下拉取官方 linux-6.18.y（约需 1~2 GB 磁盘）。
set -Eeuo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=${1:-$ROOT/work}
KERNEL_REPO=${KERNEL_REPO:-https://github.com/HiSilicon-Development/linux-6.18.y}
KERNEL_REF=${KERNEL_REF:-main}
BOARD_DTS=gk6323v100c-mediabox-q7
BOARD_DEFCONFIG=mediabox_q7_defconfig
CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}

mkdir -p "$WORK"
WORK=$(CDPATH= cd -- "$WORK" && pwd)
KERNEL="$WORK/kernel"

echo "== 工作目录：$WORK"

if [[ ! -d "$KERNEL/.git" ]]; then
    echo "== 拉取官方 linux-6.18.y ($KERNEL_REF)"
    git clone --depth=1 --branch "$KERNEL_REF" "$KERNEL_REPO" "$KERNEL"
fi

# ---------------------------------------------------------------------------
# DTB_ONLY=1：只重编设备树并重新打包，不重编 Image / modules。
# 用于「只改了 dts/」的场景（例如给 /chosen 补 bootargs），数十秒即可出包。
# 前置条件：该工作目录跑过一次完整构建，out/Image 已存在。
# ---------------------------------------------------------------------------
if [[ "${DTB_ONLY:-0}" == "1" ]]; then
    echo "== DTB_ONLY=1：只重编设备树并重新打包（不重编 Image / modules）"
    OUT="$WORK/out"
    if [[ ! -f "$OUT/Image" ]]; then
        echo "错误：找不到 $OUT/Image。DTB_ONLY 需要一次完整构建的产物，请先不带 DTB_ONLY 跑一次。" >&2
        exit 1
    fi
    cp "$ROOT/dts/$BOARD_DTS.dts" "$KERNEL/arch/arm64/boot/dts/goke/"
    if ! grep -q "$BOARD_DTS.dtb" "$KERNEL/arch/arm64/boot/dts/goke/Makefile"; then
        echo "dtb-\$(CONFIG_ARCH_GOKE) += $BOARD_DTS.dtb" \
            >> "$KERNEL/arch/arm64/boot/dts/goke/Makefile"
    fi
    make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" "$BOARD_DEFCONFIG" >/dev/null
    make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" "goke/$BOARD_DTS.dtb"
    cp "$KERNEL/arch/arm64/boot/dts/goke/$BOARD_DTS.dtb" "$OUT/"
    echo "== 重新打包"
    "$ROOT/scripts/mk-images.sh" "$OUT" "$OUT"
    echo "== 产物在 $OUT（Image 沿用上次，未重编）"
    exit 0
fi

# ---------------------------------------------------------------------------
# DTB 兜底启动补丁：必须在内核编译**之前**打。
# 本机 bootcmd 是 `bootm 0x04000000`，没有第三个 fdt 参数，内核拿不到有效
# 设备树；这段补丁让内核改用固定地址 0x03FFC000（p10 加载地址）。
# ---------------------------------------------------------------------------
echo "== 应用 DTB 兜底启动补丁"
"$ROOT/scripts/patch-dtb-fallback.sh" "$KERNEL"

echo "== 覆盖板级配置与设备树"
cp "$ROOT/configs/$BOARD_DEFCONFIG" "$KERNEL/arch/arm64/configs/"
cp "$ROOT/dts/$BOARD_DTS.dts" "$KERNEL/arch/arm64/boot/dts/goke/"
if ! grep -q "$BOARD_DTS.dtb" "$KERNEL/arch/arm64/boot/dts/goke/Makefile"; then
    echo "dtb-\$(CONFIG_ARCH_GOKE) += $BOARD_DTS.dtb" \
        >> "$KERNEL/arch/arm64/boot/dts/goke/Makefile"
fi

echo "== 编译"
make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" "$BOARD_DEFCONFIG"
make -C "$KERNEL" -j"$(nproc)" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" Image dtbs modules

OUT="$WORK/out"
rm -rf "$OUT"
mkdir -p "$OUT/modules"
cp "$KERNEL/arch/arm64/boot/Image" "$OUT/Image"
cp "$KERNEL/arch/arm64/boot/dts/goke/$BOARD_DTS.dtb" "$OUT/"
make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
    INSTALL_MOD_PATH="$OUT/modules" INSTALL_MOD_STRIP=1 modules_install

# ---------------------------------------------------------------------------
# 可选：编译树外无线驱动 UWE5621DS（不在主线）。
# 仅当 drivers-external/uwe5621/Makefile 存在时执行；否则跳过，不影响构建。
# 产物 ko 收进发布包 modules-external/，固件请自行放进 rootfs /lib/firmware。
# ---------------------------------------------------------------------------
EXT_DRV="$ROOT/drivers-external/uwe5621"
if [[ -f "$EXT_DRV/Makefile" ]]; then
    echo "== 编译树外 UWE5621DS 驱动"
    mkdir -p "$OUT/modules-external"
    make -C "$EXT_DRV" \
        ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
        KERNELDIR="$KERNEL" \
        KSRC="$KERNEL" \
        O="$KERNEL" \
        modules
    find "$EXT_DRV" -name '*.ko' -print -exec cp {} "$OUT/modules-external/" \;
else
    echo "== 未发现 drivers-external/uwe5621/Makefile，跳过树外无线驱动"
    echo "   先执行 ./scripts/fetch-uwe5622.sh 拉取并打补丁（见 drivers-external/README.uwe5621ds.md）"
fi

# ---------------------------------------------------------------------------
# 打包成 U-Boot 认得的可刷产物：boot.img（legacy uImage）+ dtbo.img（2 MiB）
# 裸 Image 刷进 p15 会停在 "Wrong Image Format for bootm command"。
# ---------------------------------------------------------------------------
echo "== 打包可刷产物"
"$ROOT/scripts/mk-images.sh" "$OUT" "$OUT"

echo "== 产物在 $OUT"
ls -l "$OUT" "$OUT/modules/lib/modules"
