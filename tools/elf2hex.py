#!/usr/bin/env python3
"""ELF32 小端 -> Verilog $readmemh 文件

用法:
    python3 tools/elf2hex.py img.elf -o img.hex [--base 0x80000000]

行为
    · 只处理 PT_LOAD 段，按 p_paddr 摆放（与 RTL 的 MEM_BASE 对齐时用 --base）
    · 输出从 base 开始、到最高段末尾为止的连续镜像；空洞填 0
    · 每个字按小端打包成 8 位十六进制一行（$readmemh 默认按字装载）

--base：镜像在内存里的起始地址。默认取最低 p_paddr。
        例如链接脚本把 .text 放在 0x8000_0000，而 MEM_BASE 也是 0x8000_0000，
        生成的 hex 第 0 个字就对应 0x8000_0000。
"""
import argparse
import pathlib
import struct
import sys

PT_LOAD = 1
EM_RISCV = 243


class Seg:
    def __init__(self, paddr, data):
        self.paddr = paddr
        self.data = data


def parse_elf32(blob: bytes, verbose=False):
    if len(blob) < 52 or blob[:4] != b"\x7fELF":
        raise SystemExit("不是 ELF 文件")
    ei_class, ei_data = blob[4], blob[5]
    if ei_class != 1:
        raise SystemExit(f"只支持 ELF32（当前 class={ei_class}）")
    if ei_data != 1:
        raise SystemExit("只支持小端 ELF")

    (e_type, e_machine, e_version, e_entry, e_phoff, e_shoff, e_flags,
     e_ehsize, e_phentsize, e_phnum) = struct.unpack_from("<HHIIIIIHHH", blob, 16)

    if verbose:
        print(f"  e_machine={e_machine} entry=0x{e_entry:08x} phnum={e_phnum}")

    segs = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        (p_type, p_offset, p_vaddr, p_paddr, p_filesz,
         p_memsz, p_flags, p_align) = struct.unpack_from("<IIIIIIII", blob, off)
        if p_type != PT_LOAD:
            continue
        if p_memsz == 0:        # 链接器可能生成空的 PT_LOAD（PHDR 占位），跳过
            continue
        data = blob[p_offset:p_offset + p_filesz]
        # .bss：memsz > filesz，多出来的部分补 0
        data = data + b"\x00" * (p_memsz - p_filesz)
        segs.append(Seg(p_paddr, data))
        if verbose:
            print(f"  PT_LOAD paddr=0x{p_paddr:08x} filesz={p_filesz} memsz={p_memsz}")

    if not segs:
        raise SystemExit("没有 PT_LOAD 段")
    return segs, e_entry


def build_image(segs, base=None):
    lo = base if base is not None else min(s.paddr for s in segs)
    hi = max(s.paddr + len(s.data) for s in segs)
    if hi <= lo:
        raise SystemExit("段范围为空")
    img = bytearray(hi - lo)
    for s in segs:
        if s.paddr < lo:
            raise SystemExit(f"段 0x{s.paddr:08x} 低于 base 0x{lo:08x}，请调整 --base")
        off = s.paddr - lo
        img[off:off + len(s.data)] = s.data
    return lo, img


def to_hex(img: bytearray):
    # 4 字节一个字，小端；末尾补 0 到 4 字节对齐
    if len(img) % 4:
        img = img + b"\x00" * (4 - len(img) % 4)
    lines = []
    for i in range(0, len(img), 4):
        w = int.from_bytes(img[i:i + 4], "little")
        lines.append(f"{w:08x}")
    return lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("elf", nargs="?")
    ap.add_argument("-o", "--out")
    ap.add_argument("--base", default=None, help="镜像起始地址，默认取最低 p_paddr")
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("--selftest", action="store_true", help="构造一个内存 ELF 自检")
    args = ap.parse_args()

    if args.selftest:
        return selftest()

    blob = pathlib.Path(args.elf).read_bytes()
    segs, entry = parse_elf32(blob, args.verbose)
    base = int(args.base, 0) if args.base else None
    lo, img = build_image(segs, base)
    lines = to_hex(img)

    if args.verbose:
        print(f"  base=0x{lo:08x} size={len(img)} bytes ({len(lines)} words)")

    if args.out:
        pathlib.Path(args.out).write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"{args.elf} -> {args.out}  ({len(lines)} words, base 0x{lo:08x})")
    else:
        print("\n".join(lines))
    return 0


def selftest():
    """不依赖工具链：手工拼一个 ELF32（两个 PT_LOAD 段），验证解析/摆放/字节序。"""

    def make_elf(segs):
        # segs: [(paddr, data)]
        ehsize, phentsize = 52, 32
        phoff = ehsize
        data_off = phoff + phentsize * len(segs)
        body = bytearray()
        ph = bytearray()
        cur = data_off
        for paddr, data in segs:
            ph += struct.pack("<IIIIIIII", PT_LOAD, cur, paddr, paddr,
                              len(data), len(data), 7, 4)
            body += data
            cur += len(data)
        eh = bytearray(52)
        eh[0:4] = b"\x7fELF"
        eh[4] = 1          # ELF32
        eh[5] = 1          # little endian
        eh[6] = 1          # version
        struct.pack_into("<HHIIIIIHHH", eh, 16,
                         2, EM_RISCV, 1, segs[0][0], phoff, 0, 0,
                         ehsize, phentsize, len(segs))
        return bytes(eh + ph + body)

    a = bytes.fromhex("13000000" "93000000")          # 两个字
    b = bytes.fromhex("37050000")                      # 一个字
    elf = make_elf([(0x8000_0000, a), (0x8000_0100, b)])
    segs, entry = parse_elf32(elf)
    lo, img = build_image(segs, 0x8000_0000)
    words = to_hex(img)

    ok = (lo == 0x8000_0000 and words[0] == "00000013" and words[1] == "00000093"
          and len(words) == 0x104 // 4 and words[0x100 // 4] == "00000537"
          and all(w == "00000000" for w in words[2:0x40]))
    if not ok:
        print("selftest FAIL")
        print(f"  lo=0x{lo:08x} words={words[:4]} last={words[0x100//4]}")
        return 1
    print("PASS: elf2hex selftest（两段摆放 / 空洞补零 / 小端字序）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
