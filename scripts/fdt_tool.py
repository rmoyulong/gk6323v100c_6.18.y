#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""最小 FDT(dtb) 解析/编辑工具，不依赖 dtc / libfdt。

用途：在 CI 或本机没有设备树编译器时，读取并就地改写 DTB 里的数值属性
（例如把 /memory 的 reg 尺寸从 2 GiB 改成 1 GiB、把 CMA 保留区按物理内存收窄）。
数值属性只改 cell 值、不改属性长度，因此结构块总长不变，无需重新编译。

用法：
  fdt_tool.py dump <blob>                         打印设备树结构
  fdt_tool.py get  <blob> <path> <prop>           读属性（原始字节 + cell 解码）
  fdt_tool.py set  <blob> <path> <prop> <idx> <v> 就地改写第 idx 个 cell（v 支持 0x/十进制）
  fdt_tool.py mem  <blob> <out> <mem_bytes> <cma_bytes>
        自动：/memory 的 reg 尺寸设为 mem_bytes，并把 reserved-memory 下最大的一块
        reusable 子节点收窄到 cma_bytes（必须仍落在 mem_bytes 之内）。
"""
import struct
import sys

FDT_MAGIC = 0xD00DFEED
FDT_BEGIN_NODE = 1
FDT_END_NODE = 2
FDT_PROP = 3
FDT_NOP = 4
FDT_END = 9


class Fdt:
    def __init__(self, data):
        self.data = bytearray(data)
        if len(self.data) < 40:
            raise ValueError("数据长度不足 40 字节，不是 FDT")
        (self.magic, self.totalsize, self.off_struct, self.off_strings,
         self.off_rsvmap, self.version, self.last_comp, self.boot_cpuid,
         self.size_strings, self.size_struct) = struct.unpack(">10I", self.data[:40])
        if self.magic != FDT_MAGIC:
            raise ValueError("魔数不是 d00dfeed（读到 %08x）" % self.magic)
        if self.totalsize > len(self.data):
            raise ValueError("totalsize %d 超出实际长度 %d" % (self.totalsize, len(self.data)))
        self.rsv = self._parse_rsv()
        self.root = self._parse_struct()

    def _parse_rsv(self):
        out = []
        off = self.off_rsvmap
        wide = self.version >= 17
        ent = 16 if wide else 8
        while off + ent <= len(self.data):
            if wide:
                addr, size = struct.unpack(">QQ", self.data[off:off + 16])
            else:
                addr, size = struct.unpack(">II", self.data[off:off + 8])
                addr, size = addr << 32, size << 32
            if addr == 0 and size == 0:
                break
            out.append((addr, size))
            off += ent
        return out

    def _str(self, nameoff):
        off = self.off_strings + nameoff
        end = self.data.find(b"\0", off)
        return self.data[off:end].decode("utf-8", "replace")

    def _parse_struct(self):
        off = self.off_struct
        end = off + self.size_struct
        root = {"name": "/", "props": {}, "children": [], "parent": None}
        stack = [root]
        cur = root
        seen_root = False
        while off < end:
            tok = struct.unpack(">I", self.data[off:off + 4])[0]
            off += 4
            if tok == FDT_BEGIN_NODE:
                nend = self.data.find(b"\0", off)
                name = self.data[off:nend].decode("utf-8", "replace")
                off = (nend + 1 + 3) & ~3
                if not seen_root:
                    # 结构块首个 FDT_BEGIN_NODE 就是根节点本身（名字通常为空串），
                    # 不能当成子节点，否则整棵树会多套一层。
                    seen_root = True
                    root["name"] = name or "/"
                    continue
                node = {"name": name, "props": {}, "children": [], "parent": cur}
                cur["children"].append(node)
                stack.append(node)
                cur = node
            elif tok == FDT_END_NODE:
                if len(stack) > 1:
                    stack.pop()
                cur = stack[-1]
            elif tok == FDT_PROP:
                ln, no = struct.unpack(">II", self.data[off:off + 8])
                off += 8
                cur["props"][self._str(no)] = (off, ln)
                off = (off + ln + 3) & ~3
            elif tok == FDT_NOP:
                pass
            elif tok == FDT_END:
                break
            else:
                raise ValueError("未知 token %d @%d" % (tok, off - 4))
        return root

    # ---- 路径查找 -----------------------------------------------------
    @staticmethod
    def _match(node, comp):
        if node["name"] == comp:
            return True
        # memory@80000000 这类带 unit 名的节点，允许用基名匹配
        return node["name"].split("@")[0] == comp

    def find(self, path):
        if path in ("/", ""):
            return self.root
        cur = self.root
        for comp in [c for c in path.split("/") if c]:
            nxt = None
            for ch in cur["children"]:
                if self._match(ch, comp):
                    nxt = ch
                    break
            if nxt is None:
                raise KeyError("路径不存在：%s（在 %s 下找不到 %s）" % (path, self.path_of(cur), comp))
            cur = nxt
        return cur

    def path_of(self, node):
        parts = []
        while node and node["parent"] is not None:
            parts.append(node["name"])
            node = node["parent"]
        return "/" + "/".join(reversed(parts))

    def walk(self, node=None):
        node = node or self.root
        yield node
        for ch in node["children"]:
            yield from self.walk(ch)

    # ---- 读取 / 改写 --------------------------------------------------
    def raw(self, node, prop):
        off, ln = node["props"][prop]
        return bytes(self.data[off:off + ln])

    def cells(self, node, prop):
        raw = self.raw(node, prop)
        if len(raw) % 4:
            raise ValueError("属性 %s 长度 %d 不是 4 的倍数" % (prop, len(raw)))
        return list(struct.unpack(">%dI" % (len(raw) // 4), raw))

    def set_cell(self, node, prop, idx, value):
        off, ln = node["props"][prop]
        n = ln // 4
        if not 0 <= idx < n:
            raise ValueError("下标 %d 超出属性 %s 的 %d 个 cell" % (idx, prop, n))
        struct.pack_into(">I", self.data, off + idx * 4, value & 0xFFFFFFFF)

    def out(self):
        return bytes(self.data)


def fmt_size(n):
    return "%d (0x%x, %d MiB)" % (n, n, n // (1 << 20))


def cell1(f, node, prop, default=None):
    """属性存在时取首 cell，否则返回 default。"""
    if prop not in node["props"]:
        return default
    return f.cells(node, prop)[0]


def ac_sc(f, node):
    """按 FDT 规矩取该节点 reg 的地址/尺寸格数：优先看父节点的 #address-cells/#size-cells。"""
    parent = node["parent"]
    ac = cell1(f, parent, "#address-cells", None) if parent else None
    sc = cell1(f, parent, "#size-cells", None) if parent else None
    if ac is None:
        ac = 2
    if sc is None:
        sc = 1
    return ac, sc


def set_reg_size(f, node, size, ac, sc, tuple_index=0):
    """就地改写 reg 中第 tuple_index 组「尺寸」字段，按 sc 个 cell 大端铺开。"""
    start = tuple_index * (ac + sc) + ac
    for k in range(sc):
        f.set_cell(node, "reg", start + k, size >> (32 * (sc - 1 - k)))


def read_reg_base(f, node, ac, sc, tuple_index=0):
    cells = f.cells(node, "reg")
    return cells[tuple_index * (ac + sc)]


def cmd_dump(blob):
    f = Fdt(blob)
    print("magic=0xd00dfeed totalsize=%d off_struct=0x%x off_strings=0x%x version=%d"
          % (f.totalsize, f.off_struct, f.off_strings, f.version))
    print("memory reservation entries: %d" % len(f.rsv))
    for a, s in f.rsv:
        print("  rsv 0x%016x .. 0x%016x  (%s)" % (a, a + s - 1, fmt_size(s)))
    for node in f.walk():
        depth = f.path_of(node).count("/") - 1
        print("%s%s" % ("  " * depth, node["name"] or "/"))
        for pname, (off, ln) in sorted(node["props"].items()):
            val = bytes(f.data[off:off + ln])
            if ln and ln % 4 == 0 and ln <= 64:
                val_cells = " ".join("%08x" % v for v in struct.unpack(">%dI" % (ln // 4), val))
                print("%s    %s = %s" % ("  " * depth, pname, val_cells))
            else:
                txt = val.decode("utf-8", "replace") if val else ""
                print("%s    %s (%d 字节) %s" % ("  " * depth, pname, ln, txt[:80]))


def cmd_get(blob, path, prop):
    f = Fdt(blob)
    node = f.find(path)
    raw = f.raw(node, prop)
    print("path=%s prop=%s len=%d" % (f.path_of(node), prop, len(raw)))
    print("raw hex: %s" % " ".join("%02x" % b for b in raw[:64]))
    if len(raw) % 4 == 0:
        print("cells  : %s" % " ".join("%08x" % v for v in struct.unpack(">%dI" % (len(raw) // 4), raw)))


def cmd_set(blob, path, prop, idx, v):
    f = Fdt(blob)
    node = f.find(path)
    f.set_cell(node, prop, int(idx), int(v, 0))
    return f


def cmd_mem(blob, out, mem_bytes, cma_bytes):
    f = Fdt(blob)
    mem = f.find("/memory")
    ac, sc = ac_sc(f, mem)
    cells = f.cells(mem, "reg")
    print("原 /memory reg: %s  (#address-cells=%d #size-cells=%d)"
          % (" ".join("0x%x" % c for c in cells), ac, sc))
    if len(cells) < ac + sc:
        raise SystemExit("错误：/memory reg 只有 %d 个 cell，装不下一组 地址+尺寸(%d+%d)"
                         % (len(cells), ac, sc))
    base = read_reg_base(f, mem, ac, sc)
    set_reg_size(f, mem, mem_bytes, ac, sc)
    print("新 /memory reg: 0x%x size=%s" % (base, fmt_size(mem_bytes)))

    # reserved-memory：逐块检查，凡越出物理内存的保留区一律收窄
    try:
        rsv = f.find("/reserved-memory")
    except KeyError:
        rsv = None
    warn = []
    if rsv is None:
        print("提示：设备树里没有 /reserved-memory 节点")
    else:
        shrink = 0
        for ch in rsv["children"]:
            if "reg" not in ch["props"]:
                continue
            cac, csc = ac_sc(f, ch)
            c = f.cells(ch, "reg")
            if len(c) < cac + csc:
                continue
            start = c[0] if cac == 1 else ((c[0] << 32) | c[1])
            size = c[cac] if csc == 1 else ((c[cac] << 32) | c[cac + 1])
            print("保留区 %-26s 0x%08x..0x%08x  %s"
                  % (f.path_of(ch), start, start + size - 1, fmt_size(size)))
            if start + size <= mem_bytes:
                continue
            if start >= mem_bytes:
                warn.append("%s 起始 0x%x 已超出物理内存 %s，未收窄（本工具只改 cell 不删节点，"
                            "如确需删除请改源 dts 后重编）"
                            % (f.path_of(ch), start, fmt_size(mem_bytes)))
                continue
            new_size = min(cma_bytes, mem_bytes - start)
            set_reg_size(f, ch, new_size, cac, csc)
            shrink += 1
            print("    -> 收窄为 0x%08x..0x%08x  %s"
                  % (start, start + new_size - 1, fmt_size(new_size)))
        if shrink == 0 and not warn:
            print("提示：所有保留区都已在 %s 之内，未做收窄" % fmt_size(mem_bytes))
    for w in warn:
        print("WARN: %s" % w)

    data = f.out()
    with open(out, "wb") as fp:
        fp.write(data)
    print("已写出 %s（%d 字节）" % (out, len(data)))


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    cmd = argv[1]
    blob = open(argv[2], "rb").read()
    if cmd == "dump":
        cmd_dump(blob)
    elif cmd == "get":
        cmd_get(blob, argv[3], argv[4])
    elif cmd == "set":
        f = cmd_set(blob, argv[3], argv[4], argv[5], argv[6])
        open(argv[2], "wb").write(f.out())
        print("已就地将 %s 的 %s[%s] 设为 0x%x" % (argv[3], argv[4], argv[5], int(argv[6], 0)))
    elif cmd == "mem":
        cmd_mem(blob, argv[3], int(argv[4], 0), int(argv[5], 0))
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
