#include <nvboard.h>
#include <Vsoc_top.h>

static TOP_NAME dut;

void nvboard_bind_all_pins(TOP_NAME *top);   // 由 auto_pin_bind.py 生成

static void single_cycle() {
  dut.clk = 0;
  dut.eval();
  dut.clk = 1;
  dut.eval();
}

int main() {
  dut.dbg_reg_addr  = 0;
  dut.dbg_dmem_addr = 0;

  nvboard_bind_all_pins(&dut);
  nvboard_init();

  dut.rst_n = 0;
  for (int i = 0; i < 16; i++) single_cycle();
  dut.rst_n = 1;

  while (true) {
    single_cycle();
    nvboard_update();     // 必须每拍调用：VGA 每拍采一个像素，UART 每 16 拍采一位
  }
  return 0;
}
