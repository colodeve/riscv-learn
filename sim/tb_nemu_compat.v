`timescale 1ns/1ps
// NEMU / AM 兼容性冒烟测试
//   · MEM_BASE = 0x8000_0000：程序从 0x8000_0000 取指，数据段也在同一基址
//   · 0xa000_0000 别名窗口：0xa0000010 写 LED，0xa00003f8 发串口
//   · ebreak 停机（mtvec==0 时的终止语义）
module tb_nemu_compat;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n     = 0;
  reg  [15:0] sw        = 16'd0;
  reg  [ 4:0] btn       = 5'd0;
  reg         uart_rx   = 1'b1;
  reg         ps2_clk   = 1'b1;
  reg         ps2_dat   = 1'b1;
  reg  [ 4:0] dbg_reg_addr  = 5'd0;
  reg  [31:0] dbg_dmem_addr = 32'd0;

  wire [15:0] led;
  wire [ 7:0] seg0, seg1, seg2, seg3, seg4, seg5, seg6, seg7;
  wire        uart_tx, vga_hsync, vga_vsync, vga_blank_n;
  wire [ 7:0] vga_r, vga_g, vga_b;
  wire [31:0] dbg_reg_data, dbg_dmem_data;

  soc_top #(
      .MEM_BASE (32'h8000_0000),
      .MEM_WORDS(4096),
      .INIT_FILE("apps/nemu_compat.hex"),
      .CORE_PIPE(1)                 // 用五级流水线核
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .sw(sw),
      .btn(btn),
      .uart_rx(uart_rx),
      .ps2_clk(ps2_clk),
      .ps2_dat(ps2_dat),
      .led(led),
      .seg0(seg0), .seg1(seg1), .seg2(seg2), .seg3(seg3),
      .seg4(seg4), .seg5(seg5), .seg6(seg6), .seg7(seg7),
      .uart_tx(uart_tx),
      .vga_hsync(vga_hsync), .vga_vsync(vga_vsync), .vga_blank_n(vga_blank_n),
      .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
      .dbg_reg_addr(dbg_reg_addr),
      .dbg_reg_data(dbg_reg_data),
      .dbg_dmem_addr(dbg_dmem_addr),
      .dbg_dmem_data(dbg_dmem_data)
  );

  integer cyc;
  integer fail = 0;
  reg     uart_start_seen = 1'b0;

  // 串口起始位 = tx 被拉低（阻塞赋值，避免与 halt 判定同沿竞争）
  always @(posedge clk) if (uart_tx === 1'b0) uart_start_seen = 1'b1;

  initial begin
    #30 rst_n = 1;
    cyc = 0;
    while (dut.core_halt !== 1'b1 && cyc < 200000) begin
      @(posedge clk);
      cyc = cyc + 1;
    end

    if (dut.core_halt !== 1'b1) begin
      $display("FAIL: 未停机 (pc=%h cycles=%0d)", dut.core_pc, cyc);
      $fatal(1);
    end
    #50;   // 给 UART 一点时间送出起始位

    // 1) 从 0x8000_0000 段取指
    if (dut.core_pc < 32'h8000_0000) begin
      $display("FAIL: pc=%h 不在 0x8000_0000 段", dut.core_pc);
      fail = fail + 1;
    end

    // 2) 0xa000 别名窗口写 LED
    if (led !== 16'ha5a5) begin
      $display("FAIL: led=%h（期望 a5a5）", led);
      fail = fail + 1;
    end

    // 3) 串口别名确实发出了字节（tx 出现过起始位）
    if (!uart_start_seen) begin
      $display("FAIL: uart_tx 没有动作");
      fail = fail + 1;
    end

    // 4) 存储区在 0x8000_0000 可读写
    dbg_dmem_addr = 32'h8000_0400;
    #1;
    if (dbg_dmem_data !== 32'h1234_5678) begin
      $display("FAIL: dmem[0x80000400]=%h（期望 12345678）", dbg_dmem_data);
      fail = fail + 1;
    end

    if (fail == 0) begin
      $display("PASS: NEMU 兼容性检查通过（0x8000_0000 取指 / 0xa000 外设 / ebreak 停机，%0d 拍）", cyc);
    end else begin
      $display("FAIL: %0d 项不通过", fail);
    end
    $finish;
  end
endmodule
