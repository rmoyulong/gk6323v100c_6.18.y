#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 拉取并预处理 UNISOC UWE5621DS 树外无线驱动（骨架脚本）。
#
# 用法：
#   ./scripts/fetch-uwe5622.sh                拉取到 drivers-external/uwe5621/ 并打补丁
#   ./scripts/fetch-uwe5622.sh --check        只报告会改什么，不动任何文件
#   ./scripts/fetch-uwe5622.sh --ref REF      指定分支/tag（默认 master）
#   ./scripts/fetch-uwe5622.sh --dest DIR     指定目标目录
#   ./scripts/fetch-uwe5622.sh --repo URL     指定驱动仓库
#
# 环境变量：UWE5622_REPO / UWE5622_REF / UWE5622_DEST
#
# 本脚本只做三件事：拉取源码 -> 打 §5 的三个补丁 -> 打印固件与加载指引。
# 不做交叉编译；编译由 scripts/build-kernel.sh 或 CI 负责（见 README.uwe5621ds.md）。
set -Eeuo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

UWE5622_REPO=${UWE5622_REPO:-https://github.com/armbian/uwe5622}
UWE5622_REF=${UWE5622_REF:-master}
DEST=${UWE5622_DEST:-$ROOT/drivers-external/uwe5621}
FW_DIR=${UWE5622_FW_DIR:-uwe5621ds}
FW_NAME=${UWE5622_FW_NAME:-wcnmodem.bin}
FW_INI=${UWE5622_FW_INI:-wifi_56630001_3ant.ini}

CHECK=0
usage() {
    sed -n '3,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}
while [[ $# -gt 0 ]]; do
    case "$1" in
        --check) CHECK=1; shift ;;
        --dest)  DEST=${2:?}; shift 2 ;;
        --ref)   UWE5622_REF=${2:?}; shift 2 ;;
        --repo)  UWE5622_REPO=${2:?}; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "未知参数：$1（-h 查看用法）" >&2; exit 2 ;;
    esac
done

say()  { printf '%s\n' "$*"; }
warn() { printf '警告：%s\n' "$*" >&2; }
step() { printf '\n== %s\n' "$*"; }

[[ $CHECK -eq 1 ]] && say "（--check 模式：只报告，不改任何文件）"

# ---------------------------------------------------------------------------
# 1. 拉取驱动
# ---------------------------------------------------------------------------
step "1/4 拉取驱动：$UWE5622_REPO ($UWE5622_REF) -> $DEST"

if [[ $CHECK -eq 0 ]]; then
    command -v git >/dev/null || { echo "缺少 git，请先安装" >&2; exit 1; }
fi

if [[ -d "$DEST/.git" ]]; then
    say "  目录已是 git 仓库，做增量更新"
    [[ $CHECK -eq 1 ]] && say "  [check] 将执行：git -C $DEST fetch && git checkout $UWE5622_REF && git pull --ff-only"
    if [[ $CHECK -eq 0 ]]; then
        git -C "$DEST" fetch --all --tags --prune
        git -C "$DEST" checkout "$UWE5622_REF"
        git -C "$DEST" pull --ff-only || warn "增量更新未快进（本地有改动？），继续用当前内容"
    fi
elif [[ -d "$DEST" && -n "$(ls -A "$DEST" 2>/dev/null | grep -v '^\.gitkeep$' || true)" ]]; then
    say "  目标目录已有内容但非 git 仓库，按"用户自备源码"处理，跳过拉取"
    say "  （如需重新拉取，请先清空 $DEST）"
else
    # 目标不存在，或只含 .gitkeep 之类的占位文件。
    # git clone 会拒绝"目标已存在且非空"，所以先克隆到临时目录，再整体搬入。
    [[ $CHECK -eq 1 ]] && say "  [check] 将执行：git clone --branch $UWE5622_REF $UWE5622_REPO $DEST"
    if [[ $CHECK -eq 0 ]]; then
        command -v git >/dev/null || { echo "缺少 git，请先安装" >&2; exit 1; }
        mkdir -p "$(dirname -- "$DEST")"
        tmp=$(mktemp -d "$(dirname -- "$DEST")/.uwe5621.clone.XXXXXX")
        rmdir "$tmp"
        git clone --branch "$UWE5622_REF" "$UWE5622_REPO" "$tmp"
        rm -rf "$DEST"
        mv "$tmp" "$DEST"
        say "  已克隆到 $DEST"
    fi
fi

# ---------------------------------------------------------------------------
# 2. 结构自检
# ---------------------------------------------------------------------------
step "2/4 校验目录结构"
for sub in unisocwcn unisocwifi; do
    if [[ -d "$DEST/$sub" ]]; then
        say "  找到 $sub/"
    else
        warn "未找到 $DEST/$sub（驱动目录名可能已变，请人工核对）"
    fi
done
[[ -d "$DEST/tty-sdio" ]] && say "  找到 tty-sdio/（蓝牙）" \
    || say "  未找到 tty-sdio/（蓝牙可选，不影响 Wi-Fi）"

# ---------------------------------------------------------------------------
# 3. 打三个补丁（见 README.uwe5621ds.md §5）
# ---------------------------------------------------------------------------
step "3/4 打补丁"

# 幂等：把一段文本插到文件最前面
ensure_head() {
    local file=$1 marker=$2 snippet=$3
    [[ -f "$file" ]] || { warn "未找到 $file（当心目录改名），跳过：$marker"; return 0; }
    if grep -qF "$marker" "$file"; then say "  已存在：$marker"; return 0; fi
    [[ $CHECK -eq 1 ]] && { say "  [check] 将写入 $marker -> $file"; return 0; }
    { printf '%s\n' "$snippet"; cat "$file"; } > "$file.tmp" && mv "$file.tmp" "$file"
    say "  已写入：$marker -> $file"
}

# 坑一：平台宏污染，把 RK/AW 宏强制置 n
patch_aml_guard() {
    local mk
    for mk in "$DEST/unisocwcn/Makefile" "$DEST/Makefile"; do
        [[ -f "$mk" ]] || continue
        ensure_head "$mk" 'AML_PLATFORM_GUARD' \
'# AML_PLATFORM_GUARD(GK6323V100C): 阻止其它平台宏注入 -DCONFIG_WCN_PARSE_DTS，
# 否则本平台静态 platform_device 会被裁掉，probe 前即 Oops。见 README §5 坑一。
CONFIG_RK_WIFI_DEVICE_UWE5621 := n
CONFIG_AW_WIFI_DEVICE_UWE5621 := n'
    done
    return 0
}

# 坑二：WCN_FW_NAME 漏了 uwe5621ds/ 前缀
patch_fw_name() {
    local f found=0
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        found=1
        if grep -q "${FW_DIR}/${FW_NAME}" "$f"; then say "  已是带前缀写法：$f"; continue; fi
        if ! grep -q "\"${FW_NAME}\"" "$f"; then
            say "  $f 含 WCN_FW_NAME 但未匹配字面量 \"${FW_NAME}\"，请人工核对"
            continue
        fi
        [[ $CHECK -eq 1 ]] && { say "  [check] 将在 $f 中把 \"${FW_NAME}\" -> \"${FW_DIR}/${FW_NAME}\""; continue; }
        sed -i "s#\"${FW_NAME}\"#\"${FW_DIR}/${FW_NAME}\"#g" "$f"
        say "  已改固件名：$f"
    done < <(grep -rl --include='*.[ch]' --include='*.mk' --include='Makefile*' \
                  'WCN_FW_NAME' "$DEST" 2>/dev/null || true)
    [[ $found -eq 0 ]] && warn "未匹配到 WCN_FW_NAME（驱动可能改名），请人工核对"
    return 0
}

# 坑三：校准 ini 查找目录默认是 /lib/firmware，本平台固件统一放 uwe5621ds/ 子目录。
# 注意 CUSTOMIZE_WIFI_CFG_PATH 在 rf_marlin3.c 里是「目录」：驱动会在其后 strcat
# 动态文件名 wifi_%8x_%dant.ini（实测 chipid 0x56630001、3 天线 -> wifi_56630001_3ant.ini），
# 所以这里只能给目录、不能给 $(src)/文件（运行时不存在源码树，且会被再拼一次文件名）。
#
# wcnmodem.bin 有两条取固件路径，必须同时落在 /lib/firmware/uwe5621ds/：
#   ① request_firmware(WCN_FW_NAME)：坑二已把名字改成 "uwe5621ds/wcnmodem.bin"，
#      内核固件加载器以 /lib/firmware/ 为搜索根，直接命中子目录；
#   ② 直读分支 load_firmware_data_path(wcn_fw_path[0] + WCN_FW_NAME)：
#      上游把 wcn_fw_path[0] 定义成 "/lib/firmware/uwe5622/"，拼上带前缀的名字会变成
#      /lib/firmware/uwe5622/uwe5621ds/wcnmodem.bin（双前缀、打不开）。
# 正解是把上游 UNISOC_FW_PATH_CONFIG 就地改成搜索根 "/lib/firmware/"（不能在文件头 export
# 同名变量——原 Makefile 后段的 := 会把它覆盖回去），于是 ② 也拼成
# /lib/firmware/ + uwe5621ds/wcnmodem.bin，两条路径一次命中。
patch_cus_config() {
    local mk="$DEST/Makefile"
    [[ -f "$mk" ]] || { warn "未找到 $mk（当心目录改名），跳过：UNISOC_WIFI_CUS_CONFIG 与固件搜索根"; return 0; }

    # ini 目录（顶层 Makefile 原本无同名定义，头部 export 即可被子 Makefile 消费）
    ensure_head "$mk" 'UNISOC_WIFI_CUS_CONFIG' \
"# GK6323V100C: 校准 ini 查找目录（运行时），驱动再拼 wifi_<chipid>_<n>ant.ini。
# 见 README §5 坑三。该值是目录，不是文件。
export UNISOC_WIFI_CUS_CONFIG := /lib/firmware/${FW_DIR}"

    # wcnmodem.bin 直读分支搜索根：上游 /lib/firmware/uwe5622/ -> /lib/firmware/
    if grep -q 'UNISOC_FW_PATH_CONFIG[[:space:]]*:=[[:space:]]*"/lib/firmware/uwe5622/"' "$mk"; then
        sed -i 's#UNISOC_FW_PATH_CONFIG[[:space:]]*:=[[:space:]]*"/lib/firmware/uwe5622/"#UNISOC_FW_PATH_CONFIG := "/lib/firmware/"#' "$mk"
        say "  已修正 wcnmodem 直读搜索根：/lib/firmware/uwe5622/ -> /lib/firmware/（与带前缀固件名配合）"
    elif grep -q 'UNISOC_FW_PATH_CONFIG[[:space:]]*:=[[:space:]]*"/lib/firmware/"' "$mk"; then
        say "  wcnmodem 直读搜索根已是 /lib/firmware/，跳过"
    else
        warn "  未匹配到上游 UNISOC_FW_PATH_CONFIG 定义，请人工核对顶层 Makefile"
    fi
    return 0
}

if [[ $CHECK -eq 0 || -d "$DEST" ]]; then
    say "  -- 坑一：平台宏守卫"
    patch_aml_guard
    say "  -- 坑二：固件名加目录前缀"
    patch_fw_name
    say "  -- 坑三：导出校准 ini 路径"
    patch_cus_config
else
    warn "目标目录不存在，跳过补丁；请先执行一次不带 --check 的拉取"
fi

# ---------------------------------------------------------------------------
# 4. 指引
# ---------------------------------------------------------------------------
step "4/4 后续步骤"
cat <<EOF
固件放置（进 rootfs，不进 Image）：只需以下两个文件
  /lib/firmware/${FW_DIR}/${FW_NAME}
  /lib/firmware/${FW_DIR}/${FW_INI}
  （wifi.cfg 为原厂老驱动所用，本社区驱动不读，无需放入；rtl/mt76xx 是 USB 网卡固件，勿拷）
  来源：原厂固件的 /vendor/firmware、/vendor/etc/firmware 或 rootfs 的 lib/firmware/。
  也可放进 firmware-external/uwe5621/，构建后随 rootfs 分发。

编码（前置：内核 defconfig 需含 CONFIG_RTC_CLASS=y，树外 sprdbt_tty.ko 引用 rtc_time64_to_tm）：
  ./scripts/build-kernel.sh          # 检测到 drivers-external/uwe5621/Makefile 会自动编 ko

板端加载时序（顺序不可颠倒，中间等 2~3 秒）：
  insmod uwe5622_bsp_sdio.ko ; sleep 3
  modprobe mac80211 cfg80211 ; insmod sprdwl_ng.ko
  insmod sprdbt_tty.ko ; modprobe hci_uart

成功判据：ls /sys/bus/sdio/devices 出现设备（ID 0x56630001）、dmesg 无固件加载失败、出现 wlan0。
详见同级 README.uwe5621ds.md。
EOF

say ""
say "完成。"
