#!/usr/bin/env python3
"""极简 RV32I 汇编器（够本项目用，不是完整工具链）。

用法:
    python3 tools/rvas.py apps/demo.S -o apps/demo.hex

支持: 标签、# / // 注释、.word / .word 数组、.align 2
指令: R 型、I 型算术/移位、load/store、branch、lui/auipc、jal/jalr
伪指令: li mv j jr ret nop beqz bnez ecall ebreak la
CSR:    csrrw csrrs csrrc csrrwi csrrsi csrrci, csrr csrw csrs csrc csrwi csrsi csrci,
        mret wfi fence fence.i
"""
import argparse
import re
import sys

ABI = {
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4,
    "t0": 5, "t1": 6, "t2": 7, "t3": 28, "t4": 29, "t5": 30, "t6": 31,
    "s0": 8, "fp": 8, "s1": 9,
    "a0": 10, "a1": 11, "a2": 12, "a3": 13, "a4": 14, "a5": 15, "a6": 16, "a7": 17,
    "s2": 18, "s3": 19, "s4": 20, "s5": 21, "s6": 22, "s7": 23,
    "s8": 24, "s9": 25, "s10": 26, "s11": 27,
}

R_TYPE = {
    "add": (0b000, 0b0000000), "sub": (0b000, 0b0100000),
    "sll": (0b001, 0b0000000), "slt": (0b010, 0b0000000),
    "sltu": (0b011, 0b0000000), "xor": (0b100, 0b0000000),
    "srl": (0b101, 0b0000000), "sra": (0b101, 0b0100000),
    "or": (0b110, 0b0000000), "and": (0b111, 0b0000000),
    # M 扩展（funct7 = 0000001）
    "mul": (0b000, 0b0000001), "mulh": (0b001, 0b0000001),
    "mulhsu": (0b010, 0b0000001), "mulhu": (0b011, 0b0000001),
    "div": (0b100, 0b0000001), "divu": (0b101, 0b0000001),
    "rem": (0b110, 0b0000001), "remu": (0b111, 0b0000001),
}
I_TYPE = {"addi": 0b000, "slti": 0b010, "sltiu": 0b011, "xori": 0b100,
          "ori": 0b110, "andi": 0b111}
SHIFT_TYPE = {"slli": (0b001, 0b0000000), "srli": (0b101, 0b0000000),
              "srai": (0b101, 0b0100000)}
LOAD_TYPE = {"lb": 0b000, "lh": 0b001, "lw": 0b010,
             "lbu": 0b100, "lhu": 0b101}
STORE_TYPE = {"sb": 0b000, "sh": 0b001, "sw": 0b010}
BRANCH_TYPE = {"beq": 0b000, "bne": 0b001, "blt": 0b100,
               "bge": 0b101, "bltu": 0b110, "bgeu": 0b111}

# 机器模式 CSR 编号（够本项目的陷阱/计数测试用）
CSR = {
    "mstatus": 0x300, "misa": 0x301, "mie": 0x304, "mtvec": 0x305,
    "mscratch": 0x340, "mepc": 0x341, "mcause": 0x342, "mtval": 0x343,
    "mip": 0x344, "mcycle": 0xB00, "minstret": 0xB02,
    "mcycleh": 0xB80, "minstreth": 0xB82,
    "mvendorid": 0xF11, "marchid": 0xF12, "mimpid": 0xF13, "mhartid": 0xF14,
}

CSR_OP = {"csrrw": 0b001, "csrrs": 0b010, "csrrc": 0b011,
          "csrrwi": 0b101, "csrrsi": 0b110, "csrrci": 0b111}


def reg(tok):
    tok = tok.strip()
    if tok in ABI:
        return ABI[tok]
    m = re.fullmatch(r"x(\d+)", tok)
    if m and 0 <= int(m.group(1)) < 32:
        return int(m.group(1))
    raise ValueError(f"未知寄存器: {tok}")


def imm(tok, labels):
    tok = tok.strip()
    m = re.fullmatch(r"'(?:\\(.)|(.))'", tok)
    if m:
        if m.group(1):
            return {"n": 10, "t": 9, "r": 13, "0": 0, "\\": 92, "'": 39}.get(
                m.group(1), ord(m.group(1)))
        return ord(m.group(2))
    try:
        return int(tok, 0)
    except ValueError:
        if tok not in labels:
            raise ValueError(f"未知标签: {tok}")
        return labels[tok]


def csr(tok):
    t = tok.strip().lower()
    if t in CSR:
        return CSR[t]
    try:
        v = int(t, 0)
    except ValueError:
        raise ValueError(f"未知 CSR: {tok}")
    if not 0 <= v <= 0xFFF:
        raise ValueError(f"CSR 编号越界: {tok}")
    return v


def enc_csr(f3, csr_addr, src, rd):
    return ((csr_addr & 0xFFF) << 20) | ((src & 0x1F) << 15) | \
           ((f3 & 0x7) << 12) | ((rd & 0x1F) << 7) | 0b1110011


def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(im, rs1, f3, rd, op):
    return ((im & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(im, rs2, rs1, f3, op):
    im &= 0xFFF
    return ((im >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((im & 0x1F) << 7) | op


def enc_b(im, rs2, rs1, f3, op):
    im &= 0x1FFF
    b12 = (im >> 12) & 1
    b11 = (im >> 11) & 1
    b10_5 = (im >> 5) & 0x3F
    b4_1 = (im >> 1) & 0xF
    return (b12 << 31) | (b10_5 << 25) | (rs2 << 20) | (rs1 << 15) | \
           (f3 << 12) | (b4_1 << 8) | (b11 << 7) | op


def enc_u(im20, rd, op):
    return ((im20 & 0xFFFFF) << 12) | (rd << 7) | op


def enc_j(im, rd, op):
    im &= 0x1FFFFF
    b20 = (im >> 20) & 1
    b10_1 = (im >> 1) & 0x3FF
    b11 = (im >> 11) & 1
    b19_12 = (im >> 12) & 0xFF
    return (b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) | (rd << 7) | op


def strip_comment(line):
    for mark in ("#", "//", ";"):
        i = line.find(mark)
        if i >= 0:
            line = line[:i]
    return line.strip()


def split_ops(s):
    ops, depth, cur, quote = [], 0, "", False
    for ch in s:
        if ch == "'":
            quote = not quote
        elif not quote:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
        if ch == "," and depth == 0 and not quote:
            ops.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        ops.append(cur.strip())
    return ops


def mem_operand(tok, labels):
    m = re.fullmatch(r"(.+)?\(\s*(\w+)\s*\)", tok.strip())
    if not m:
        raise ValueError(f"访存操作数格式错误: {tok}")
    off = imm(m.group(1), labels) if m.group(1) else 0
    if not -2048 <= off <= 2047:
        raise ValueError(f"访存偏移超出 12 位有符号范围(±2048): {tok}"
                         f"  —— 用 lui 把基址指到附近再访存")
    return off, reg(m.group(2))


def assemble(src):
    raw = []
    for lineno, line in enumerate(src.splitlines(), 1):
        text = strip_comment(line)
        if not text:
            continue
        raw.append((lineno, text))

    # ---- 第一遍：计算标签地址 ----
    labels, pc = {}, 0
    for lineno, text in raw:
        m = re.match(r"^([A-Za-z_]\w*):\s*(.*)$", text)
        if m:
            labels[m.group(1)] = pc
            text = m.group(2).strip()
            if not text:
                continue
        parts = text.split(None, 1)
        op = parts[0].lower()
        if op == ".word":
            pc += 4 * len(split_ops(parts[1]))
        elif op == ".align":
            pc = (pc + 3) & ~3
        elif op in ("add", "sub", "and", "or", "xor", "sll", "srl", "sra", "slt", "sltu"):
            pc += 8 if False else 4
        elif op == "li":
            val = imm(split_ops(parts[1])[1], labels)
            pc += 4 if -2048 <= val <= 2047 else 8
        elif op == "la":
            pc += 8
        else:
            pc += 4

    # ---- 第二遍：生成机器码 ----
    out, pc = [], 0
    for lineno, text in raw:
        m = re.match(r"^([A-Za-z_]\w*):\s*(.*)$", text)
        if m:
            text = m.group(2).strip()
            if not text:
                continue
        parts = text.split(None, 1)
        op = parts[0].lower()
        ops = split_ops(parts[1]) if len(parts) > 1 else []
        n_before = len(out)

        def here_target(tok):
            return imm(tok, labels) - pc

        try:
            if op == ".word":
                for o in ops:
                    out.append(imm(o, labels) & 0xFFFFFFFF)
                pc += 4 * len(ops)
                continue
            if op == ".align":
                continue

            if op in R_TYPE:
                f3, f7 = R_TYPE[op]
                out.append(enc_r(f7, reg(ops[2]), reg(ops[1]), f3, reg(ops[0]), 0b0110011))
            elif op in I_TYPE:
                out.append(enc_i(imm(ops[2], labels), reg(ops[1]), I_TYPE[op], reg(ops[0]), 0b0010011))
            elif op in SHIFT_TYPE:
                f3, f7 = SHIFT_TYPE[op]
                sh = imm(ops[2], labels) & 0x1F
                out.append(enc_r(f7, sh, reg(ops[1]), f3, reg(ops[0]), 0b0010011))
            elif op in LOAD_TYPE:
                off, rs1 = mem_operand(ops[1], labels)
                out.append(enc_i(off, rs1, LOAD_TYPE[op], reg(ops[0]), 0b0000011))
            elif op in STORE_TYPE:
                off, rs1 = mem_operand(ops[1], labels)
                out.append(enc_s(off, reg(ops[0]), rs1, STORE_TYPE[op], 0b0100011))
            elif op in BRANCH_TYPE:
                out.append(enc_b(here_target(ops[2]), reg(ops[1]), reg(ops[0]),
                                 BRANCH_TYPE[op], 0b1100011))
            elif op == "lui":
                out.append(enc_u(imm(ops[1], labels), reg(ops[0]), 0b0110111))
            elif op == "auipc":
                out.append(enc_u(imm(ops[1], labels), reg(ops[0]), 0b0010111))
            elif op == "jal":
                if len(ops) == 1:
                    out.append(enc_j(here_target(ops[0]), 1, 0b1101111))
                else:
                    out.append(enc_j(here_target(ops[1]), reg(ops[0]), 0b1101111))
            elif op == "jalr":
                if len(ops) == 1:
                    out.append(enc_i(0, reg(ops[0]), 0b000, 1, 0b1100111))
                else:
                    off, rs1 = mem_operand(ops[1], labels)
                    out.append(enc_i(off, rs1, 0b000, reg(ops[0]), 0b1100111))
            elif op == "li":
                val = imm(ops[1], labels)
                rd = reg(ops[0])
                if -2048 <= val <= 2047:
                    out.append(enc_i(val, 0, 0b000, rd, 0b0010011))
                else:
                    hi = (val + 0x800) >> 12
                    lo = val - (hi << 12)
                    out.append(enc_u(hi, rd, 0b0110111))
                    out.append(enc_i(lo, rd, 0b000, rd, 0b0010011))
            elif op == "la":
                rd = reg(ops[0])
                off = here_target(ops[1])
                hi = (off + 0x800) >> 12
                lo = off - (hi << 12)
                out.append(enc_u(hi, rd, 0b0010111))
                out.append(enc_i(lo, rd, 0b000, rd, 0b0010011))
            elif op == "mv":
                out.append(enc_i(0, reg(ops[1]), 0b000, reg(ops[0]), 0b0010011))
            elif op == "not":
                out.append(enc_i(-1, reg(ops[1]), 0b100, reg(ops[0]), 0b0010011))
            elif op == "neg":
                out.append(enc_r(0b0100000, reg(ops[1]), 0, 0b000, reg(ops[0]), 0b0110011))
            elif op == "j":
                out.append(enc_j(here_target(ops[0]), 0, 0b1101111))
            elif op == "jr":
                out.append(enc_i(0, reg(ops[0]), 0b000, 0, 0b1100111))
            elif op == "ret":
                out.append(enc_i(0, 1, 0b000, 0, 0b1100111))
            elif op == "nop":
                out.append(0x00000013)
            elif op == "beqz":
                out.append(enc_b(here_target(ops[1]), 0, reg(ops[0]), 0b000, 0b1100011))
            elif op == "bnez":
                out.append(enc_b(here_target(ops[1]), 0, reg(ops[0]), 0b001, 0b1100011))
            elif op == "ecall":
                out.append(0x00000073)
            elif op == "ebreak":
                out.append(0x00100073)
            elif op == "mret":
                out.append(0x30200073)
            elif op == "wfi":
                out.append(0x10500073)
            elif op == "fence":
                out.append(0x0FF0000F)
            elif op == "fence.i":
                out.append(0x0000100F)
            elif op in CSR_OP:
                f3 = CSR_OP[op]
                if op.endswith("i"):
                    src = imm(ops[2], labels) & 0x1F
                else:
                    src = reg(ops[2])
                out.append(enc_csr(f3, csr(ops[1]), src, reg(ops[0])))
            elif op == "csrr":                      # csrr rd, csr  -> csrrs rd, csr, x0
                out.append(enc_csr(0b010, csr(ops[1]), 0, reg(ops[0])))
            elif op in ("csrw", "csrs", "csrc"):    # csr?  csr, rs  -> csr? x0, csr, rs
                f3 = {"csrw": 0b001, "csrs": 0b010, "csrc": 0b011}[op]
                out.append(enc_csr(f3, csr(ops[0]), reg(ops[1]), 0))
            elif op in ("csrwi", "csrsi", "csrci"): # csr?i csr, uimm -> csr?i x0, csr, uimm
                f3 = {"csrwi": 0b101, "csrsi": 0b110, "csrci": 0b111}[op]
                out.append(enc_csr(f3, csr(ops[0]), imm(ops[1], labels) & 0x1F, 0))
            else:
                raise ValueError(f"不支持的指令: {op}")
        except Exception as e:
            raise SystemExit(f"{lineno}: {text}\n  -> {e}")

        pc += 4 * (len(out) - n_before)

    return out, labels


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("-o", "--out", default=None)
    ap.add_argument("--base", default="0x0", help="程序起始地址（用于标签计算）")
    args = ap.parse_args()

    with open(args.src, encoding="utf-8") as f:
        code, labels = assemble(f.read())

    out = args.out
    if out is None:
        out = re.sub(r"\.[sS]$", "", args.src) + ".hex"

    with open(out, "w", encoding="utf-8") as f:
        for w in code:
            f.write(f"{w:08x}\n")

    print(f"{args.src} -> {out}  ({len(code)} words, {len(labels)} labels)")
    for k, v in labels.items():
        print(f"  {k}: 0x{v:04x}")


if __name__ == "__main__":
    main()
