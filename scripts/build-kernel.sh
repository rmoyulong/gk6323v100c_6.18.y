#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 本地构建 GK6323V100C MediaBox Q7（1 GiB）的 Linux 6.18.y 内核，
# 产出「大分区（作者/官方 5 分区）」布局的 p4 kernel.img 与 modules.tar.gz。
# 与 .github/workflows/build-kernel.yml 等价，供没有 CI 的环境使用。
#
# 内核 / 模块版本串统一为 <内核版本>-mediabox_q7，例如 6.18.67-mediabox_q7
# （= uname -r = 模块 vermagic = /lib/modules 目录名）。板名必须作后缀：
# depmod 只接受以「数字.数字」开头的版本串，写成 mediabox_q7_6.18.67 会在
# modules_install 最后一步报 Bad version passed。做法见 scripts/kernel-release.sh：
# 命令行接管 KERNELRELEASE，因此下面每一次 make 都必须带上
# KERNELRELEASE="$REL"，漏掉会导致版本串不一致。
#
# 用法：
#   ./scripts/build-kernel.sh /path/to/工作目录
#
# 首次执行会在工作目录下拉取官方 linux-6.18.y（约需 1~2 GB 磁盘）。
# 需要宿主机装有 gcc-aarch64-linux-gnu、bc bison flex、libssl-dev libelf-dev、
# device-tree-compiler、python3。
set -Eeuo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=${1:-$ROOT/work}
KERNEL_REPO=${KERNEL_REPO:-https://github.com/HiSilicon-Development/linux-6.18.y}
KERNEL_REF=${KERNEL_REF:-main}
BOARD_DTS=gk6323v100c-mediabox-q7
BOARD_DEFCONFIG=mediabox_q7_defconfig
CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}
RELEASE_SUFFIX=${RELEASE_SUFFIX:-mediabox_q7}

mkdir -p "$WORK"
WORK=$(CDPATH= cd -- "$WORK" && pwd)
KERNEL="$WORK/kernel"
OUT="$WORK/out"

echo "== 工作目录：$WORK"

if [[ ! -d "$KERNEL/.git" ]]; then
    echo "== 拉取官方 linux-6.18.y ($KERNEL_REF)"
    git clone --depth=1 --branch "$KERNEL_REF" "$KERNEL_REPO" "$KERNEL"
fi

# 统一版本串：<内核版本>-mediabox_q7。必须在任何一次 make 之前算好。
REL=$(RELEASE_SUFFIX="$RELEASE_SUFFIX" bash "$ROOT/scripts/kernel-release.sh" "$KERNEL")
echo "== 内核版本串：$REL（模块目录 lib/modules/$REL）"

# ---------------------------------------------------------------------------
# DTB_ONLY=1：只重编设备树并重新组装 kernel.img，不重编 Image / modules。
# 用于「只改了 dts/」的场景（例如调 bootargs）。前置条件：out/Image 已存在。
# ---------------------------------------------------------------------------
if [[ "${DTB_ONLY:-0}" == "1" ]]; then
    echo "== DTB_ONLY=1：只重编设备树并重新组装 kernel.img"
    if [[ ! -f "$OUT/Image" ]]; then
        echo "错误：找不到 $OUT/Image，请先不带 DTB_ONLY 跑一次完整构建。" >&2
        exit 1
    fi
    cp "$ROOT/dts/$BOARD_DTS.dts" "$KERNEL/arch/arm64/boot/dts/goke/"
    make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
        KERNELRELEASE="$REL" "$BOARD_DEFCONFIG" >/dev/null
    make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
        KERNELRELEASE="$REL" "goke/$BOARD_DTS.dtb"
    cp "$KERNEL/arch/arm64/boot/dts/goke/$BOARD_DTS.dtb" "$OUT/"
    python3 "$ROOT/scripts/make-bundle-kernel.py" \
        --skeleton "$ROOT/scripts/bundle-skeleton.bin" \
        --image "$OUT/Image" --dtb "$OUT/$BOARD_DTS.dtb" \
        --out "$OUT/kernel.img" --name "$REL"
    echo "== 产物在 $OUT（Image 沿用上次，未重编）"
    exit 0
fi

echo "== 覆盖板级配置与设备树"
cp "$ROOT/configs/$BOARD_DEFCONFIG" "$KERNEL/arch/arm64/configs/"
cp "$ROOT/dts/$BOARD_DTS.dts" "$KERNEL/arch/arm64/boot/dts/goke/"
if ! grep -q "$BOARD_DTS.dtb" "$KERNEL/arch/arm64/boot/dts/goke/Makefile"; then
    echo "dtb-\$(CONFIG_ARCH_GOKE) += $BOARD_DTS.dtb" \
        >> "$KERNEL/arch/arm64/boot/dts/goke/Makefile"
fi

echo "== 编译"
make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
    KERNELRELEASE="$REL" "$BOARD_DEFCONFIG"
make -C "$KERNEL" -j"$(nproc)" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
    KERNELRELEASE="$REL" Image dtbs modules

rm -rf "$OUT"
mkdir -p "$OUT/modules"
cp "$KERNEL/arch/arm64/boot/Image" "$OUT/Image"
cp "$KERNEL/arch/arm64/boot/dts/goke/$BOARD_DTS.dtb" "$OUT/"
make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
    KERNELRELEASE="$REL" \
    INSTALL_MOD_PATH="$OUT/modules" INSTALL_MOD_STRIP=1 modules_install

# ---------------------------------------------------------------------------
# 可选：编译树外无线驱动 UWE5621DS（不在主线），编进 modules.tar.gz。
#
# 这是标准 kbuild 外部模块，入口必须是
#   make -C <内核树> M=<驱动目录> ... modules
# 不能反过来用 make -C <驱动目录>：那样 kbuild 不介入，顶层 Makefile 里的
# $(src) 为空，会报 `cd: can't cd to /unisocwcn/` 与 `No rule to make target`。
# 三个 CONFIG 与上游 dkms.conf 的 MAKE 行保持一致：
#   CONFIG_AW_WIFI_DEVICE_UWE5622=y 选中 unisocwcn WCN 核心（产出 uwe5622_bsp_sdio）
#   CONFIG_WLAN_UWE5622=m            产出 sprdwl_ng（Wi-Fi）
#   CONFIG_TTY_OVERY_SDIO=m          产出 sprdbt_tty（蓝牙 TTY over SDIO）
# 传的是 UWE5622 选择宏，与坑一守卫强制置 n 的 UWE5621 宏不冲突。
# ---------------------------------------------------------------------------
EXT_DRV="$ROOT/drivers-external/uwe5621"
MODTREE="$OUT/modules/lib/modules/$REL"
if [[ -f "$EXT_DRV/Makefile" ]]; then
    echo "== 编译树外 UWE5621DS 驱动（kbuild M= 外部模块）"
    make -C "$KERNEL" M="$EXT_DRV" \
        ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
        KERNELRELEASE="$REL" \
        CONFIG_AW_WIFI_DEVICE_UWE5622=y \
        CONFIG_WLAN_UWE5622=m \
        CONFIG_TTY_OVERY_SDIO=m \
        modules

    # 装进模块树 extra/uwe5621/，随 modules.tar.gz 一起进 rootfs
    # WCN 核心模块名 = <BSP_CHIP_ID>_bsp_sdio：走上游 dkms.conf 的
    # CONFIG_AW_WIFI_DEVICE_UWE5622=y 时为 uwe5622_bsp_sdio.ko（个别平台宏产出 uwe5621_*）。
    install -d "$MODTREE/extra/uwe5621"
    for ko in uwe5622_bsp_sdio.ko uwe5621_bsp_sdio.ko sprdwl_ng.ko sprdbt_tty.ko; do
        src_ko="$(find "$EXT_DRV" -name "$ko" -print -quit)"
        if [[ -z "$src_ko" ]]; then
            case "$ko" in uwe562?_bsp_sdio.ko) continue ;; esac
            echo "错误：树外驱动缺少 $ko" >&2; exit 1
        fi
        cp -f "$src_ko" "$MODTREE/extra/uwe5621/$ko"
        if command -v "${CROSS_COMPILE}strip" >/dev/null 2>&1; then
            "${CROSS_COMPILE}strip" --strip-unneeded "$MODTREE/extra/uwe5621/$ko" || true
        fi
        echo "  + extra/uwe5621/$ko"
    done
    ls "$MODTREE/extra/uwe5621"/*_bsp_sdio.ko >/dev/null 2>&1 \
        || { echo "错误：树外驱动缺少 uwe562?_bsp_sdio.ko" >&2; exit 1; }

    # 重建 depmod，把三个树外模块加进 modules.dep
    depmod -b "$OUT/modules" "$REL"
    echo "  depmod 已更新（含 uwe562?/uwe5622_bsp_sdio / sprdwl_ng / sprdbt_tty）"
else
    echo "== 未发现 drivers-external/uwe5621/Makefile，跳过树外无线驱动"
    echo "   先执行 ./scripts/fetch-uwe5622.sh 拉取（见 drivers-external/README.uwe5621ds.md）"
fi

# ---------------------------------------------------------------------------
# 打包：modules.tar.gz（解进 rootfs）+ kernel.img（大分区 p4 bundle）
# ---------------------------------------------------------------------------
echo "== 打包 modules.tar.gz"
"$ROOT/scripts/make-modules-tar.sh" "$OUT/modules/lib/modules" "$OUT/modules.tar.gz" --release "$REL"

echo "== 组装 p4 kernel.img"
python3 "$ROOT/scripts/make-bundle-kernel.py" \
    --skeleton "$ROOT/scripts/bundle-skeleton.bin" \
    --image "$OUT/Image" --dtb "$OUT/$BOARD_DTS.dtb" \
    --out "$OUT/kernel.img" --name "$REL"

echo "== 产物在 $OUT"
ls -l "$OUT" | sed -n '1,40p'
echo
echo "== 版本串核对"
echo "   modules.tar.gz 内：lib/modules/$REL/"
echo "   板端应见：uname -r -> $REL，模块 depmod 目标也是 $REL"
