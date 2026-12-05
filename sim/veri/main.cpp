// Verilator 回归驱动：与 sim/tb_regress.v 输出格式完全一致，供 tools/regress.py 解析。
//
//   HALT pc=<hex> cycles=<dec>
//   INSTR <dec>
//   REG x<idx> <hex>      x1..x31
//   MEM <byte_off> <hex>  dmem 前 16 个字
//   TIMEOUT pc=<hex> cycles=<dec>
//
// 用法: ./regress_mc +hex=build/regress/arith.hex [+max_cycles=2000000]
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "Vtb_top.h"
#include "verilated.h"

static Vtb_top *top;
static long long cyc = 0;

// 一个时钟周期：先低后高，各 eval 一次（与 nvboard 的 single_cycle 一致）
static inline void tick() {
  top->clk = 0;
  top->eval();
  top->clk = 1;
  top->eval();
  cyc++;
}

static void dump_state() {
  printf("HALT pc=%08x cycles=%lld\n", (unsigned)top->core_pc, cyc);
  printf("INSTR %u\n", (unsigned)top->core_instret);

  for (int i = 1; i < 32; i++) {
    top->dbg_reg_addr = (unsigned)i;
    top->eval();
    printf("REG x%d %08x\n", i, (unsigned)top->dbg_reg_data);
  }
  for (int i = 0; i < 16; i++) {
    top->dbg_dmem_addr = (unsigned)(i * 4);
    top->eval();
    printf("MEM %08x %08x\n", i * 4, (unsigned)top->dbg_dmem_data);
  }
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);

  long long max_cycles = 2000000;
  for (int i = 1; i < argc; i++) {
    if (std::strncmp(argv[i], "+max_cycles=", 12) == 0)
      max_cycles = std::atoll(argv[i] + 12);
  }

  top = new Vtb_top;

  top->clk = 0;
  top->rst_n = 0;
  top->dbg_reg_addr = 0;
  top->dbg_dmem_addr = 0;

  // 复位保持 4 个周期后再释放（这几拍不计入 cycles，与 sim/tb_regress.v 一致）
  for (int i = 0; i < 4; i++) tick();
  top->rst_n = 1;
  cyc = 0;

  while (!top->core_halt && cyc < max_cycles) tick();

  if (!top->core_halt) {
    printf("TIMEOUT pc=%08x cycles=%lld\n", (unsigned)top->core_pc, cyc);
  } else {
    dump_state();
  }

  top->final();
  delete top;
  return 0;
}
