#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""把作者/官方 CM311-5S 的 p4「kernel.img」适配成本机（1 GiB 内存）版本。

脚本自动识别两种 p4 布局：

A) bundle（本刷机包实际使用的形态）
   整个 p4 是一枚 legacy uImage：-A arm -O u-boot -T standalone -C gzip，
   载入地址 0x12000000。解压后是一段自解压引导码 + 真设备树 + arm64 Linux Image；
   引导码把三者搬到固定物理地址（BL31→0x08020000、DTB→0x00020000、Image→0x02000000）。
   本脚本：解压 → 只就地改设备树的 /memory 与 CMA（长度不变，避免搬动后续块）→
   重新 gzip → 重算 ih_size / ih_dcrc / ih_hcrc → 重新拼回 16 MiB 分区镜像。

B) compact（官方在线更新脚本 update-cm311-5s.sh.in 使用）
   ATF(BL31) 占偏移 0 起 2 MiB，DTB 占偏移 2 MiB 起 64 KiB 槽位，uImage 紧随其后。
   本脚本：只把 64 KiB 槽位里的 DTB 就地改写，ATF 与 uImage 一字不动。

两种做法都不改内核 Image、不改分区布局，因此 BL31 记录与刷机分区表仍然有效。

用法：
  make-kernel-img.py <源 kernel.img> <输出 kernel.img> [--mem 1G] [--cma 256M]
"""
import argparse
import gzip
import hashlib
import importlib.util
import os
import pathlib
import struct
import sys
import tempfile
import zlib

MIB = 1 << 20
KIB = 1 << 10
ATF_SLOT = 2 * MIB
DTB_SLOT = 64 * KIB
IMG_SIZE = 16 * MIB
UIMAGE_MAGIC = 0x27051956
FDT_MAGIC = 0xD00DFEED
IH_ARCH_ARM = 2
IH_OS_UBOOT = 17
IH_TYPE_STANDALONE = 1
IH_COMP_GZIP = 1


def die(msg):
    print("::error::%s" % msg, file=sys.stderr)
    raise SystemExit(1)


def warn(msg):
    print("WARN: %s" % msg)


def parse_size(text):
    s = text.strip().upper()
    mult = 1
    if s.endswith("G"):
        mult, s = 1 << 30, s[:-1]
    elif s.endswith("M"):
        mult, s = 1 << 20, s[:-1]
    elif s.endswith("K"):
        mult, s = 1 << 10, s[:-1]
    return int(s, 0) * mult


def load_fdt_tool():
    here = pathlib.Path(__file__).resolve().parent
    spec = importlib.util.spec_from_file_location("fdt_tool", here / "fdt_tool.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def patch_dtb(fdt_tool, body, mem, cma):
    """就地改写 DTB 的 /memory 与 CMA，返回新字节；长度必须与原来一致。"""
    before = len(body)
    with tempfile.TemporaryDirectory() as td:
        out = os.path.join(td, "patched.dtb")
        fdt_tool.cmd_mem(body, out, mem, cma)
        new = open(out, "rb").read()
    if len(new) != before:
        die("改写后 DTB 长度从 %d 变成 %d；就地改写不应改变长度" % (before, len(new)))
    return new


def find_fdt_candidates(raw):
    out = []
    i = 0
    while True:
        j = raw.find(b"\xd0\x0d\xfe\xed", i)
        if j < 0:
            break
        tot = struct.unpack(">I", raw[j + 4:j + 8])[0]
        if 0 < tot <= len(raw) - j:
            out.append((j, tot))
        i = j + 1
    return out


def do_bundle(src, mem, cma, fdt_tool):
    hdr = src[:64]
    magic, hcrc, tm, size, load, ep, dcrc, os_, arch, typ, comp = struct.unpack(">7I4B", hdr[:32])
    if magic != UIMAGE_MAGIC:
        die("bundle 布局：偏移 0 不是 legacy uImage 头")
    name = hdr[32:64].rstrip(b"\0").decode("utf-8", "replace")
    print("uImage : name=%r size=%d load=0x%x ep=0x%x os=%d arch=%d type=%d comp=%d"
          % (name, size, load, ep, os_, arch, typ, comp))
    if arch != IH_ARCH_ARM or typ != IH_TYPE_STANDALONE or comp != IH_COMP_GZIP or os_ != IH_OS_UBOOT:
        warn("uImage 不是预期的 -A arm -O u-boot -T standalone -C gzip，继续按 bundle 处理")

    payload = src[64:64 + size]
    got = zlib.crc32(payload) & 0xFFFFFFFF
    if got != dcrc:
        die("bundle 布局：payload crc32 %08x 与头里 ih_dcrc %08x 不符" % (got, dcrc))
    print("payload: %d 字节，crc32 校验通过" % len(payload))

    raw = gzip.decompress(payload)
    print("解压后 : %d 字节（0x%x）" % (len(raw), len(raw)))

    cands = []
    for off, tot in find_fdt_candidates(raw):
        try:
            f = fdt_tool.Fdt(raw[off:off + tot])
            f.find("/memory")
            cands.append((off, tot))
        except Exception:
            pass
    if len(cands) != 1:
        die("bundle 布局：解压后含 /memory 的设备树有 %d 个，应当恰好 1 个（候选 %s）"
            % (len(cands), [hex(o) for o, _ in cands]))
    off, tot = cands[0]
    print("设备树 : 偏移 0x%x，%d 字节（就地改写，位置与长度都不变）" % (off, tot))

    patched = patch_dtb(fdt_tool, raw[off:off + tot], mem, cma)
    newraw = raw[:off] + patched + raw[off + tot:]

    newpayload = gzip.compress(newraw, compresslevel=9, mtime=0)
    print("重新压缩: %d 字节（原 %d，分区内余量充足）" % (len(newpayload), len(payload)))
    if 64 + len(newpayload) > IMG_SIZE:
        die("重新压缩后 %d 字节，超出 16 MiB 分区" % (64 + len(newpayload)))

    newhdr = bytearray(hdr)
    struct.pack_into(">I", newhdr, 12, len(newpayload))
    struct.pack_into(">I", newhdr, 24, zlib.crc32(newpayload) & 0xFFFFFFFF)
    newhdr[4:8] = b"\0\0\0\0"
    struct.pack_into(">I", newhdr, 4, zlib.crc32(bytes(newhdr)) & 0xFFFFFFFF)
    img = bytearray(IMG_SIZE)
    img[0:64] = newhdr
    img[64:64 + len(newpayload)] = newpayload
    return bytes(img)


def do_compact(src, mem, cma, fdt_tool):
    dtb_raw = bytes(src[ATF_SLOT:ATF_SLOT + DTB_SLOT])
    magic, totalsize = struct.unpack(">II", dtb_raw[:8])
    if magic != FDT_MAGIC:
        die("compact 布局：偏移 2 MiB 处魔数不是 d00dfeed（读到 %08x）" % magic)
    if not 0 < totalsize <= DTB_SLOT:
        die("compact 布局：DTB totalsize %d 超出 %d 字节槽位" % (totalsize, DTB_SLOT))
    print("设备树 : 偏移 2 MiB，totalsize=%d（槽位 %d）" % (totalsize, DTB_SLOT))
    patched = patch_dtb(fdt_tool, dtb_raw[:totalsize], mem, cma)

    img = bytearray(src)
    img[ATF_SLOT:ATF_SLOT + DTB_SLOT] = bytes(DTB_SLOT)
    img[ATF_SLOT:ATF_SLOT + len(patched)] = patched
    atf_before = hashlib.sha256(bytes(src[:ATF_SLOT]).hex().encode()).hexdigest()
    _ = atf_before  # 仅占位，实际校验放在下面
    if hashlib.sha256(bytes(src[:ATF_SLOT])).hexdigest() != hashlib.sha256(bytes(img[:ATF_SLOT])).hexdigest():
        die("compact 布局：ATF（前 2 MiB）被改动")
    if bytes(src[-512:]) != bytes(img[-512:]):
        die("compact 布局：末扇区 BL31 记录被改动")
    print("ATF 与末扇区记录：原样保留")
    return bytes(img)


def main():
    ap = argparse.ArgumentParser(description="生成适配本机内存的 p4 kernel.img")
    ap.add_argument("src")
    ap.add_argument("out")
    ap.add_argument("--mem", default="1G", help="物理内存容量，默认 1G")
    ap.add_argument("--cma", default="256M", help="CMA 保留区收窄后的容量，默认 256M")
    ap.add_argument("--layout", default="auto", choices=["auto", "bundle", "compact"])
    args = ap.parse_args()

    mem = parse_size(args.mem)
    cma = parse_size(args.cma)
    fdt_tool = load_fdt_tool()

    if not os.path.isfile(args.src):
        die("找不到源 kernel.img：%s" % args.src)
    src = bytes(open(args.src, "rb").read())
    if len(src) != IMG_SIZE:
        die("源镜像 %d 字节，应为 16 MiB (%d 字节) 的整分区镜像" % (len(src), IMG_SIZE))

    if args.layout == "auto":
        if struct.unpack(">I", src[:4])[0] == UIMAGE_MAGIC:
            layout = "bundle"
        elif struct.unpack(">I", src[ATF_SLOT:ATF_SLOT + 4])[0] == FDT_MAGIC:
            layout = "compact"
        else:
            die("无法自动识别布局：偏移 0 非 uImage、偏移 2 MiB 非 DTB；请用 --layout 指定")
    else:
        layout = args.layout
    print("布局   : %s（%s）" % (layout, "自动识别" if args.layout == "auto" else "手动指定"))

    out = do_bundle(src, mem, cma, fdt_tool) if layout == "bundle" \
        else do_compact(src, mem, cma, fdt_tool)

    with open(args.out, "wb") as fp:
        fp.write(out)
    print("已写出 : %s（%d 字节）" % (args.out, len(out)))
    print("写入目标：/dev/mmcblk0p4（16 MiB 整分区）")


if __name__ == "__main__":
    main()
