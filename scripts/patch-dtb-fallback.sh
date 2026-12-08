#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 给内核 arch/arm64/kernel/head.S 插一段 DTB 兜底代码（哨兵注释 GK6323_DTB_FALLBACK）。
#
# 本机 U-Boot 的 bootcmd 是 `bootm 0x04000000`，**没有第三个 fdt 参数**：它把
# dtbo 分区读到固定地址 0x03FFC000，但放进 x0 的不是 FDT。内核 primary_entry
# 一进来就校验 x0 处的 fdt 魔数，无效则改用固定地址 0x03FFC000。
#
# 这段逻辑与 7.4 线（仓库 GK6323V100C）完全一致，照搬过来即可。
#
# 用法：
#   ./scripts/patch-dtb-fallback.sh <内核源码根>
#
# 幂等：带哨兵，重复执行只插一次；锚点不唯一时直接中止，不猜位置硬插。
set -Eeuo pipefail

KSRC=${1:?用法: patch-dtb-fallback.sh <内核源码根>}
HS="$KSRC/arch/arm64/kernel/head.S"
[ -f "$HS" ] || { echo "::error::找不到 $HS" >&2; exit 1; }

if grep -q 'GK6323_DTB_FALLBACK' "$HS"; then
    echo "OK   已存在 DTB 兜底代码，跳过插入"
    exit 0
fi

# 锚点必须唯一。head.S 里 `bl preserve_boot_args` 出现在 primary_entry 中，
# 正常只有 1 处；多于 1 处说明树被改过，拒绝盲目插入。
N=$(grep -cE '^[[:space:]]*bl[[:space:]]+preserve_boot_args[[:space:]]*$' "$HS" || true)
if [ "$N" -ne 1 ]; then
    echo "::error::head.S 里 bl preserve_boot_args 出现 $N 次（期望 1 次），拒绝盲目插入" >&2
    exit 1
fi

# 寄存器只用 x20/x21，绝不碰 x19：x19 由上一行 record_mmu_state 写入，保存
# 「进内核时 MMU 是否已开」，后面还要读它。preserve_boot_args 返回后 x21 已是
# scratch，可安全使用。
#
# 0x03FFC000 必须「低位 movz + 高位 movk」：movz #0xc000 → 0xC000，
# movk #0x03ff, lsl #16 → 0x03FFC000。
#
# 魔数比较有大小端坑：FDT 魔数 0xd00dfeed 在内存里按大端存放，ldr 按小端读出来
# 是 0xedfe0dd0，故 ldr 之后补一条 rev 把字节序翻正再比较。
TMP=$(mktemp)
printf '%b\n' \
  '\t/* GK6323_DTB_FALLBACK: U-Boot passes ATAGS addr in x0; if x0 is not a valid FDT, use 0x03FFC000 */' \
  '\tldr\tw20, [x0]' \
  '\trev\tw20, w20' \
  '\tmovz\tw21, #0xd00d, lsl #16' \
  '\tmovk\tw21, #0xfeed' \
  '\tcmp\tw20, w21' \
  '\tb.eq\t1f' \
  '\tmovz\tx0, #0xc000' \
  '\tmovk\tx0, #0x03ff, lsl #16' \
  '1:' > "$TMP"

awk 'FNR==NR{ins=ins $0 ORS; next}
     /^[[:space:]]*bl[[:space:]]+preserve_boot_args[[:space:]]*$/ && !d {printf "%s", ins; d=1}
     {print}' "$TMP" "$HS" > "$HS.new"
mv "$HS.new" "$HS"
rm -f "$TMP"

echo "OK   DTB 兜底代码已插入"
grep -n -B2 -A11 'GK6323_DTB_FALLBACK' "$HS" || true
echo "启动逻辑：内核第一时间校验 x0 处的 fdt 魔数，无效则自动读取 0x03FFC000（p10 固定加载地址）"
