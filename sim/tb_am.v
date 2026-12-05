`timescale 1ns/1ps
// AM / RT-Thread 程序运行器：
//   · 程序链接在 0x8000_0000，内存按 MEM_WORDS 配置
//   · 把 UART TX 的字节解码后直接打到终端（$write("%c")）
//   · 遇到 ebreak（AM 的 halt）停机并报告
//
// 用法: vvp sim/am_test.vvp +hex=build/am_hello.hex
module tb_am;
  parameter [31:0] MEM_BASE  = 32'h8000_0000;
  parameter        MEM_WORDS = 16384;    // 64KB：AM 默认栈顶在镜像后 32KB
  parameter        USE_PIPE  = 1;
  parameter        UART_CPB  = 1;    // 仿真用 1 时钟/位，加快串口

  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n = 0;
  reg  [15:0] sw    = 16'd0;
  reg  [ 4:0] btn   = 5'd0;
  reg         uart_rx = 1'b1, ps2_clk = 1'b1, ps2_dat = 1'b1;
  reg  [ 4:0] dbg_reg_addr  = 5'd0;
  reg  [31:0] dbg_dmem_addr = 32'd0;

  wire [15:0] led;
  wire [ 7:0] seg0, seg1, seg2, seg3, seg4, seg5, seg6, seg7;
  wire        uart_tx, vga_hsync, vga_vsync, vga_blank_n;
  wire [ 7:0] vga_r, vga_g, vga_b;
  wire [31:0] dbg_reg_data, dbg_dmem_data;

  soc_top #(
      .MEM_BASE (MEM_BASE),
      .MEM_WORDS(MEM_WORDS),
      .INIT_FILE(""),
      .CORE_PIPE(USE_PIPE),
      .UART_CLK_PER_BIT(UART_CPB)
  ) dut (
      .clk(clk), .rst_n(rst_n), .sw(sw), .btn(btn),
      .uart_rx(uart_rx), .ps2_clk(ps2_clk), .ps2_dat(ps2_dat),
      .led(led),
      .seg0(seg0), .seg1(seg1), .seg2(seg2), .seg3(seg3),
      .seg4(seg4), .seg5(seg5), .seg6(seg6), .seg7(seg7),
      .uart_tx(uart_tx),
      .vga_hsync(vga_hsync), .vga_vsync(vga_vsync), .vga_blank_n(vga_blank_n),
      .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
      .dbg_reg_addr(dbg_reg_addr), .dbg_reg_data(dbg_reg_data),
      .dbg_dmem_addr(dbg_dmem_addr), .dbg_dmem_data(dbg_dmem_data)
  );

  // ---------------- 串口输出 ----------------
  // 直接观察 mmio -> uart 的握手（uart_tx_start/uart_tx_data），
  // 与真实 UART 发送的是同一份字节流；波形级解码在 tb_soc 里验证。
  integer nchars = 0;
  always @(posedge clk) begin
    if (dut.u_mmio.uart_tx_start) begin
      $write("%c", dut.u_mmio.uart_tx_data);
      $fflush;
      nchars = nchars + 1;
    end
  end

  integer cyc = 0;
  initial begin
    #30 rst_n = 1;
    while (dut.core_halt !== 1'b1 && cyc < 4000000) begin
      @(posedge clk);
      cyc = cyc + 1;
    end

    if (dut.core_halt !== 1'b1) begin
      $display("\n[am] TIMEOUT  pc=%h cycles=%0d", dut.core_pc, cyc);
      $finish;
    end
    #2000;   // 等最后一个字节发完
    $display("\n[am] HALT pc=%h cycles=%0d uart_bytes=%0d", dut.core_pc, cyc, nchars);
    $finish;
  end
endmodule
