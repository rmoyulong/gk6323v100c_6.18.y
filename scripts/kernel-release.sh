#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 计算本仓统一的内核 / 模块版本串：mediabox_q7_<内核版本>
#
# 为什么不能在 .config 里写 CONFIG_LOCALVERSION：
#   内核 release 串 = KERNELVERSION（VERSION.PATCHLEVEL.SUBLEVEL+EXTRAVERSION）
#   加 localversion，localversion 只能接在后面，做不出「板名前缀」形态。
#   例：CONFIG_LOCALVERSION="-mediabox-q7" 只会得到 6.18.67-mediabox-q7。
#
# 本仓改用「命令行接管 KERNELRELEASE」：
#   内核顶层 Makefile 里有
#       ifeq ($(origin KERNELRELEASE),file)
#       filechk_kernel.release = $(srctree)/scripts/setlocalversion $(srctree)
#       else
#       filechk_kernel.release = echo $(KERNELRELEASE)
#       endif
#   命令行传入的变量 origin 为 `command line`（非 file），走 else 分支，
#   于是该值被原样写进 include/config/kernel.release 与
#   include/generated/utsrelease.h，进而决定 uname -r、模块 vermagic
#   与 /lib/modules/<release> 目录名。因此构建时必须把本脚本的输出
#   通过 `make ... KERNELRELEASE=...` 传给每一次 make（含 modules_install）。
#
# 用法：
#   ./scripts/kernel-release.sh <内核源码树>
#   -> mediabox_q7_6.18.67
#
# 前缀可用环境变量 RELEASE_PREFIX 覆盖（默认 mediabox_q7），
# 7.4 线共用本脚本即可得到 mediabox_q7_7.4.0-rc3 这类同构版本串。
set -Eeuo pipefail

KSRC=${1:?用法: kernel-release.sh <内核源码树>}
PREFIX=${RELEASE_PREFIX:-mediabox_q7}

[ -d "$KSRC" ] || { echo "::error::内核源码树不存在: $KSRC" >&2; exit 1; }
[ -f "$KSRC/Makefile" ] || { echo "::error::$KSRC 下没有顶层 Makefile，不是内核源码树" >&2; exit 1; }

KVER=""
if command -v make >/dev/null 2>&1; then
    # 内核自带 target，且属无 .config 也可执行的集合
    KVER=$(make -s -C "$KSRC" kernelversion 2>/dev/null || true)
fi

if [ -z "$KVER" ]; then
    # 退路：按顶层 Makefile 的拼法读四个字段（KERNELVERSION 就是这么拼的）
    get() { sed -n "s/^$1[[:space:]]*=[[:space:]]*//p" "$KSRC/Makefile" | head -1; }
    V=$(get VERSION); P=$(get PATCHLEVEL); S=$(get SUBLEVEL); E=$(get EXTRAVERSION)
    [ -n "$V" ] && [ -n "$P" ] || {
        echo "::error::无法从 $KSRC/Makefile 解析 VERSION/PATCHLEVEL" >&2; exit 1; }
    KVER="$V.$P.$S$E"
fi

case "$KVER" in
    *[!0-9A-Za-z.\-+_]*)
        echo "::error::解析出的内核版本串含异常字符: $KVER" >&2; exit 1 ;;
esac

echo "${PREFIX}_${KVER}"
