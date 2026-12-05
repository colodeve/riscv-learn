#!/usr/bin/env python3
"""多程序自动回归。

用法:
    python3 tools/regress.py                 # 跑 apps/tests/*.S 全部
    python3 tools/regress.py arith mem       # 只跑指定用例
    python3 tools/regress.py -v              # 打印每个检查项

每个 .S 文件里用注释声明期望值：
    # EXPECT: x3 == 7
    # EXPECT: mem[0] == 0x0123807f
    # EXPECT: x3 == @after          # @label 会解析成标签地址，支持 +- 运算
"""
import argparse
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TESTS = ROOT / "apps" / "tests"
BUILD = ROOT / "build" / "regress"
VVP = BUILD / "regress.vvp"          # iverilog 后端（--iverilog 时使用）

# Verilator 后端：RTL 编成 C++ 可执行文件，单个程序约 3ms（iverilog 约 50ms）
VERI_OUT = ROOT / "build" / "veri"
VERI_BIN = {False: VERI_OUT / "obj_mc" / "regress_mc",
            True: VERI_OUT / "obj_pipe" / "regress_pipe"}
SIM = "verilator"                    # --iverilog 可切回 iverilog
_BUILT = set()


def sh(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def soc_sources():
    return sorted(str(p) for p in (ROOT / "src").rglob("*.v"))


def build_sim(pipe=False):
    """准备仿真后端。Verilator 一次编两个核，之后复用。"""
    if SIM == "verilator":
        if pipe in _BUILT:
            return
        if all(b.exists() for b in VERI_BIN.values()):
            _BUILT.update({False, True})
            return
        r = sh(["make", "-s", "veri-build"], cwd=str(ROOT))
        if r.returncode != 0:
            print("Verilator 构建失败（可用 --iverilog 回退）：")
            print(r.stdout + r.stderr)
            sys.exit(1)
        _BUILT.update({False, True})
        return

    BUILD.mkdir(parents=True, exist_ok=True)
    cmd = ["iverilog", "-g2012", "-o", str(VVP), "-s", "tb_regress"]
    if pipe:
        cmd += ["-Ptb_regress.USE_PIPE=1"]
    cmd += [*soc_sources(), str(ROOT / "sim" / "tb_regress.v")]
    r = sh(cmd)
    if r.returncode != 0:
        print("编译失败：")
        print("\n".join(cmd))
        print(r.stdout + r.stderr)
        sys.exit(1)


def run_hex(hexf, pipe=False):
    """跑一个 hex，返回 (stdout+stderr)。两个后端命令行参数一致。"""
    if SIM == "verilator":
        r = sh([str(VERI_BIN[pipe]), f"+hex={hexf}"], cwd=str(ROOT))
    else:
        r = sh(["vvp", str(VVP), f"+hex={hexf}"], cwd=str(ROOT))
    return r.stdout + r.stderr


def assemble(src, hexf):
    r = sh([sys.executable, str(ROOT / "tools" / "rvas.py"), str(src), "-o", str(hexf)])
    if r.returncode != 0:
        raise SystemExit(f"汇编失败 {src}:\n{r.stdout}{r.stderr}")
    labels = {}
    for line in r.stdout.splitlines():
        m = re.match(r"\s*(\w+):\s*0x([0-9a-fA-F]+)", line)
        if m:
            labels[m.group(1)] = int(m.group(2), 16)
    return labels


SAFE_EXPR = re.compile(r"^[0-9a-fA-FxX_+\-*/() <>&|^~]+$")


def eval_expr(expr, labels):
    def sub(m):
        name = m.group(1)
        if name not in labels:
            raise SystemExit(f"未知标签: @{name}")
        return str(labels[name])

    text = re.sub(r"@(\w+)", sub, expr)
    if not SAFE_EXPR.match(text):
        raise SystemExit(f"非法期望表达式: {expr}")
    return int(eval(text, {"__builtins__": {}}, {})) & 0xFFFFFFFF


def parse_expected(src):
    expected = []
    for line in src.read_text(encoding="utf-8").splitlines():
        m = re.search(r"#\s*EXPECT:\s*(\S+)\s*==\s*(.+)$", line)
        if m:
            expected.append((m.group(1), m.group(2).strip()))
    return expected


def run_sim(hexf, pipe=False):
    out = run_hex(hexf, pipe)
    regs, mems, halted, cycles, instrs = {}, {}, False, 0, 0
    for line in out.splitlines():
        m = re.match(r"HALT pc=(\S+) cycles=(\d+)", line)
        if m:
            halted, cycles = True, int(m.group(2))
            continue
        if line.startswith("TIMEOUT"):
            return None, None, 0, out
        m = re.match(r"INSTR (\d+)", line)
        if m:
            instrs = int(m.group(1))
            continue
        m = re.match(r"REG x(\d+) ([0-9a-fA-FxX]+)", line)
        if m:
            regs[int(m.group(1))] = m.group(2)
            continue
        m = re.match(r"MEM ([0-9a-fA-F]+) ([0-9a-fA-FxX]+)", line)
        if m:
            mems[int(m.group(1), 16)] = m.group(2)
    if not halted:
        return None, None, 0, out
    return regs, mems, (cycles, instrs), out


def check_one(src, verbose, args_pipe=False):
    name = src.stem
    hexf = BUILD / f"{name}.hex"
    labels = assemble(src, hexf)
    expected = parse_expected(src)

    regs, mems, stat, raw = run_sim(hexf, args_pipe)
    if regs is None:
        print(f"[{name}] FAIL 超时/未 halt")
        if verbose:
            print(raw)
        return 0, len(expected), []

    cycles, _ = stat

    fails = []
    for lhs, rhs in expected:
        want = eval_expr(rhs, labels)
        if lhs.startswith("x") and lhs[1:].isdigit():
            got_s = regs.get(int(lhs[1:]), "x")
        elif lhs.startswith("mem["):
            off = int(lhs[4:-1])
            got_s = mems.get(off, "x")
        elif lhs == "pc":
            got_s = "x"   # 未单独记录，保留扩展位
        else:
            fails.append((lhs, rhs, "未知左值"))
            continue
        try:
            got = int(got_s, 16)
        except ValueError:
            got = None
        if got is None or got != want:
            fails.append((lhs, f"0x{want:08x}", got_s))
        elif verbose:
            print(f"  ok {lhs} = 0x{want:08x}")

    ok = len(expected) - len(fails)
    status = "PASS" if not fails else "FAIL"
    print(f"[{name}] {status} {ok}/{len(expected)} 检查通过, {cycles} 拍")
    for lhs, want, got in fails:
        print(f"    {lhs}: 期望 {want}, 实际 {got}")
    return ok, len(expected), fails


def compare(srcs):
    """同一批程序分别跑多周期核与五级流水线核，输出 CPI 对比表。"""
    build_sim(False)
    build_sim(True)

    print(f"{'程序':<10}{'退休指令':>8}{'多周期':>9}{'CPI':>7}{'流水线':>9}{'CPI':>7}{'加速':>8}")
    print("-" * 74)
    tot_i = tot_mc = tot_pp = 0
    for src in srcs:
        hexf = BUILD / f"{src.stem}.hex"
        assemble(src, hexf)
        _, _, mc_stat, _ = run_sim(hexf, False)
        _, _, pp_stat, _ = run_sim(hexf, True)
        mc_cyc, mc_i = mc_stat
        pp_cyc, pp_i = pp_stat
        instrs = mc_i
        if not mc_cyc or not pp_cyc:
            print(f"{src.stem:<10} 运行失败")
            continue
        tot_i += instrs
        tot_mc += mc_cyc
        tot_pp += pp_cyc
        print(f"{src.stem:<10}{instrs:>8}{mc_cyc:>9}{mc_cyc/instrs:>7.2f}"
              f"{pp_cyc:>9}{pp_cyc/instrs:>7.2f}{mc_cyc/pp_cyc:>7.2f}x")
    print("-" * 74)
    print(f"{'合计':<10}{tot_i:>8}{tot_mc:>9}{tot_mc/tot_i:>7.2f}"
          f"{tot_pp:>9}{tot_pp/tot_i:>7.2f}{tot_mc/tot_pp:>7.2f}x")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("names", nargs="*", help="只跑这些用例（默认全部）")
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("--pipe", action="store_true", help="用五级流水线核 (rv32i_pipe) 跑")
    ap.add_argument("--compare", action="store_true", help="多周期 vs 五级流水线 CPI 对比")
    ap.add_argument("--iverilog", action="store_true",
                    help="用 iverilog 后端（默认 Verilator，快 15x 以上）")
    args = ap.parse_args()

    global SIM
    if args.iverilog:
        SIM = "iverilog"

    srcs = sorted(TESTS.glob("*.S"))
    if args.names:
        want = set(args.names)
        srcs = [s for s in srcs if s.stem in want]
    if not srcs:
        raise SystemExit("找不到测试用例（apps/tests/*.S）")

    if args.compare:
        compare(srcs)
        return

    global VVP
    if args.pipe and SIM == "iverilog":
        VVP = BUILD / "regress_pipe.vvp"
    build_sim(args.pipe)

    total_ok = total = 0
    bad = []
    for src in srcs:
        ok, n, fails = check_one(src, args.verbose, args.pipe)
        total_ok += ok
        total += n
        if fails or ok != n:
            bad.append(src.stem)

    print()
    if bad:
        print(f"FAIL: {len(bad)} 个用例失败 -> {', '.join(bad)}   ({total_ok}/{total} 项)")
        sys.exit(1)
    print(f"PASS: {len(srcs)} 个程序, {total_ok}/{total} 项检查全部通过")


if __name__ == "__main__":
    main()
